///|
priv struct Component {
  center : Point
  width : Int32
  height : Int32
  fill : Double
}

///|
pub struct Registration {
  corners : ArrayView[Point]
  orientation : Int32
  contrast : Double
  manual : Bool
  priv transform : Projection
}

///|
fn marker_mask(
  image : GrayImage,
  threshold : Int32,
  step : Int32,
) -> (Int32, Int32, FixedArray[Byte]) {
  let width = image.width / step
  let height = image.height / step
  let mask = FixedArray::makei(width * height, i => {
    let x = i % width * step + step / 2
    let y = i / width * step + step / 2
    if image.pixel(x, y) <= threshold {
      b'\x01'
    } else {
      b'\x00'
    }
  })
  (width, height, mask)
}

///|
fn fill_component(
  mask : FixedArray[Byte],
  width : Int32,
  height : Int32,
  start : Int32,
  step : Int32,
) -> Component {
  let queue = [start]
  mask[start] = b'\x00'
  let mut cursor = 0
  let mut left = width
  let mut right = 0
  let mut top = height
  let mut bottom = 0
  let mut sum_x = 0L
  let mut sum_y = 0L
  while cursor < queue.length() {
    let at = queue[cursor]
    cursor += 1
    let x = at % width
    let y = at / width
    left = @cmp.minimum(left, x)
    right = @cmp.maximum(right, x)
    top = @cmp.minimum(top, y)
    bottom = @cmp.maximum(bottom, y)
    sum_x += x.to_int64()
    sum_y += y.to_int64()
    if x > 0 {
      flood_add(mask, queue, at - 1)
    }
    if x + 1 < width {
      flood_add(mask, queue, at + 1)
    }
    if y > 0 {
      flood_add(mask, queue, at - width)
    }
    if y + 1 < height {
      flood_add(mask, queue, at + width)
    }
  }
  let w = right - left + 1
  let h = bottom - top + 1
  let count = queue.length().to_double()
  {
    center: {
      x: sum_x.to_double() / count * step.to_double() + (step / 2).to_double(),
      y: sum_y.to_double() / count * step.to_double() + (step / 2).to_double(),
    },
    width: w,
    height: h,
    fill: count / (w * h).to_double(),
  }
}

///|
fn flood_add(mask : FixedArray[Byte], queue : Array[Int32], at : Int32) -> Unit {
  if mask[at] != b'\x00' {
    mask[at] = b'\x00'
    queue.push(at)
  }
}

///|
fn marker_candidates(image : GrayImage, threshold : Int32) -> Array[Component] {
  let longest = @cmp.maximum(image.width, image.height)
  let step = @cmp.maximum(1, (longest + 1299) / 1300)
  let (width, height, mask) = marker_mask(image, threshold, step)
  let minimum = @cmp.maximum(4, @cmp.minimum(width, height) / 90)
  let maximum = @cmp.maximum(minimum, @cmp.minimum(width, height) / 8)
  let candidates : Array[Component] = []
  for i in 0..<mask.length() {
    if mask[i] == b'\x01' {
      let c = fill_component(mask, width, height, i, step)
      if c.width >= minimum &&
        c.height >= minimum &&
        c.width <= maximum &&
        c.height <= maximum &&
        c.width.to_double() <= c.height.to_double() * 2.3 &&
        c.height.to_double() <= c.width.to_double() * 2.3 &&
        c.fill >= 0.54 {
        candidates.push(c)
      }
    }
  }
  candidates
}

///|
fn group_candidates(
  image : GrayImage,
  components : Array[Component],
) -> Array[Array[Component]] {
  let groups : Array[Array[Component]] = [[], [], [], []]
  let mid_x = image.width.to_double() * 0.5
  let mid_y = image.height.to_double() * 0.5
  let anchors = [
    point(0, 0),
    point(image.width - 1, 0),
    point(image.width - 1, image.height - 1),
    point(0, image.height - 1),
  ]
  for component in components {
    let side = if component.center.x < mid_x { 0 } else { 1 }
    let quadrant = if component.center.y < mid_y { side } else { 3 - side }
    groups[quadrant].push(component)
  }
  for i in 0..<4 {
    let anchor = anchors[i]
    groups[i].sort_by((a, b) => {
      let d1 = a.center.distance_squared(anchor)
      let d2 = b.center.distance_squared(anchor)
      d1.compare(d2)
    })
    while groups[i].length() > 4 {
      ignore(groups[i].pop())
    }
  }
  groups
}

///|
fn check_pilot(
  image : GrayImage,
  template : Template,
  transform : Projection,
) -> Double? {
  let mut darkest_light = 255.0
  let mut lightest_dark = 0.0
  for index in 0..<(CODE_BITS + 4) {
    guard patch_mean(image, transform, point(pilot_x(index), PILOT_Y), 2)
      is Some(value) else {
      return None
    }
    if pilot_bit(template, index) {
      lightest_dark = @cmp.maximum(lightest_dark, value)
    } else {
      darkest_light = @cmp.minimum(darkest_light, value)
    }
  }
  let contrast = darkest_light - lightest_dark
  if contrast >= 42.0 && lightest_dark <= 170.0 {
    Some(contrast)
  } else {
    None
  }
}

///|
fn evaluate_quad(
  image : GrayImage,
  template : Template,
  corners : Array[Point],
) -> Registration? {
  if !convex_quad(corners) ||
    quad_area(corners) <
    image.width.to_double() * image.height.to_double() * 0.12 {
    return None
  }
  let mut best : Registration? = None
  for orientation in 0..<4 {
    let ordered = Array::makei(4, i => corners[(i + orientation) % 4])
    if projection(template_markers(), ordered) is Some(transform) &&
      check_pilot(image, template, transform) is Some(contrast) {
      if best is Some(previous) && previous.contrast > contrast {
        continue
      }
      best = Some({
        corners: ordered[:],
        orientation,
        contrast,
        manual: false,
        transform,
      })
    }
  }
  best
}

///|
pub fn register(
  image : GrayImage,
  template : Template,
) -> Registration raise MarkError {
  if image.width < 240 || image.height < 240 {
    raise RegistrationFailed("image needs at least 240 pixels on both axes")
  }
  // ponytail: capture should place a registration square in each quadrant.
  // Arbitrary in-frame rotation or a small off-center page needs a wider search.
  for threshold in [95, 135, 165] {
    let groups = group_candidates(image, marker_candidates(image, threshold))
    let mut best : Registration? = None
    for upper_left in groups[0] {
      for upper_right in groups[1] {
        for lower_right in groups[2] {
          for lower_left in groups[3] {
            let corners = [
              upper_left.center,
              upper_right.center,
              lower_right.center,
              lower_left.center,
            ]
            if evaluate_quad(image, template, corners) is Some(result) {
              if best is Some(previous) && previous.contrast >= result.contrast {
                continue
              }
              best = Some(result)
            }
          }
        }
      }
    }
    if best is Some(result) {
      return result
    }
  }
  raise RegistrationFailed(
    "four corner marks and matching template code were not found",
  )
}

///|
pub fn Registration::rectify(
  self : Registration,
  image : GrayImage,
) -> GrayImage raise MarkError {
  warp(image, self.transform, PAGE_WIDTH, PAGE_HEIGHT)
}

///|
/// Use the four printed square centers in template order after automatic
/// registration fails. The printed layout code remains mandatory.
pub fn register_corners(
  image : GrayImage,
  template : Template,
  centers : Array[Point],
) -> Registration raise MarkError {
  if centers.length() != 4 || !convex_quad(centers) {
    raise RegistrationFailed(
      "corners must form a clockwise convex quadrilateral",
    )
  }
  for center in centers {
    if !(center.x >= 0.0 &&
      center.y >= 0.0 &&
      center.x < image.width.to_double() &&
      center.y < image.height.to_double()) {
      raise RegistrationFailed("corner center lies outside the original image")
    }
  }
  guard projection(template_markers(), centers) is Some(transform) else {
    raise RegistrationFailed("corner centers do not define a stable transform")
  }
  guard check_pilot(image, template, transform) is Some(contrast) else {
    raise RegistrationFailed(
      "manual corner centers do not match the printed layout code",
    )
  }
  {
    corners: centers.copy()[:],
    orientation: 0,
    contrast,
    manual: true,
    transform,
  }
}
