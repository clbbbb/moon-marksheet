///|
fn test_sheet() -> (Template, GrayImage) raise MarkError {
  let template = Template::new("Review Fixture", [
    { options: 4, max_marks: 1, },
    { options: 4, max_marks: 1, },
    { options: 4, max_marks: 1, },
    { options: 4, max_marks: 2, },
    { options: 4, max_marks: 1, },
  ])
  let image = render_fixture(template, [
    Ink::solid(0, 1),
    { question: 1, option: 3, darkness: 58, radius: 7, dx: 0, dy: 0, },
    Ink::solid(3, 3),
    Ink::solid(3, 1),
    Ink::solid(4, 0),
    Ink::solid(4, 2),
  ])
  (template, image)
}

///|
test "registration and decisions survive perspective and exposure changes" {
  let (template, base) = test_sheet()
  let skew = simulate_capture(
    base,
    900,
    1250,
    [point(60, 10), point(879, 90), point(827, 1200), point(20, 1140)],
    65,
    6,
    777U,
  )
  for image in [base, skew] {
    let recognized = scan(image, template)
    assert_eq(recognized.pending(), [1, 4])
    assert_eq(recognized.readings[0].finding, Accepted)
    assert_eq(recognized.readings[0].selected.to_owned(), [1])
    assert_eq(recognized.readings[1].finding, Ambiguous)
    assert_eq(recognized.readings[2].finding, Blank)
    assert_eq(recognized.readings[3].selected.to_owned(), [1, 3])
    assert_eq(recognized.readings[4].finding, TooMany)
    assert_true(recognized.registration.contrast > 42.0)
    let crop = recognized.crop(image, 0, 1)
    assert_true(crop.width > 12 && crop.height > 12)
    assert_true(crop.pixel(crop.width / 2, crop.height / 2) < 90)
    assert_eq(recognized.registration.rectify(image).width, PAGE_WIDTH)
  }
}

///|
test "all four right-angle orientations are decoded by the printed pilot" {
  let (template, image) = test_sheet()
  let portrait = [point(0, 0), point(839, 0), point(839, 1187), point(0, 1187)]
  let landscape = [point(0, 0), point(1187, 0), point(1187, 839), point(0, 839)]
  for rotation in 0..<4 {
    let frame = if rotation % 2 == 0 { portrait } else { landscape }
    let ordered = Array::makei(4, i => frame[(i + rotation) % 4])
    let width = if rotation % 2 == 0 { 840 } else { 1188 }
    let height = if rotation % 2 == 0 { 1188 } else { 840 }
    let captured = simulate_capture(image, width, height, ordered, 0, 0, 7U)
    let recognized = scan(captured, template)
    assert_eq(recognized.registration.orientation, rotation)
    assert_eq(recognized.pending(), [1, 4])
    assert_eq(recognized.readings[0].selected.to_owned(), [1])
  }
}

///|
test "missing marks, different templates and unrelated images fail registration" {
  let (template, image) = test_sheet()
  let second = Template::new("Wrong Layout Code", template.questions.to_owned())
  let cropped = image.crop(0, 0, image.width - 65, image.height)
  let blank = GrayImage::new(
    300,
    300,
    Bytes::from_array(FixedArray::make(90000, b'\xff')[:]),
  )
  for
    (photo, config) in [(image, second), (cropped, template), (blank, template)] {
    let rejected = try {
      ignore(scan(photo, config))
      false
    } catch {
      RegistrationFailed(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "projective geometry round-trips individual points" {
  let from = [point(0, 0), point(600, 0), point(600, 800), point(0, 800)]
  let to = [point(71, 41), point(540, 18), point(637, 791), point(14, 750)]
  let map = projection(from, to).unwrap()
  let back = projection(to, from).unwrap()
  for
    original in [
      from[0],
      from[1],
      from[2],
      from[3],
      point(301, 403),
      point(41, 701),
    ] {
    let moved = map.map(original.x, original.y).unwrap()
    let restored = back.map(moved.x, moved.y).unwrap()
    assert_true(original.distance_squared(restored) < 0.000000001)
  }
  assert_true(
    projection(from, [point(0, 0), point(2, 2), point(1, 1), point(4, 4)])
    is None,
  )
}

///|
test "poor image quality remains pending rather than becoming blank" {
  let (template, base) = test_sheet()
  let policy = DetectionPolicy::new(0.13, 0.4, 90.0, 1.0)
  let recognized = scan(base, template, policy~)
  assert_eq(recognized.pending(), [0, 1, 2, 3, 4])
  for reading in recognized.readings {
    assert_eq(reading.finding, PoorImage)
  }
}

///|
test "evidence rejects a same-sized image that was not scanned" {
  let (template, image) = test_sheet()
  let scanned = scan(image, template)
  let other = render_fixture(template, [Ink::solid(0, 2)])
  let rejected = try {
    ignore(scanned.crop(other, 0, 1))
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(rejected)
}

///|
test "inner-edge ink is reviewed and old journals preserve legacy decisions" {
  let template = Template::uniform("Offset ink", 1, 4, 1)
  let image = render_fixture(template, [
    { question: 0, option: 0, darkness: 250, radius: 4, dx: 7, dy: 0, },
  ])
  let modern = scan(image, template)
  assert_eq(modern.readings[0].finding, Ambiguous)
  assert_true(modern.readings[0].bubbles[0].score < modern.policy.possible)
  let samples = CalibrationCase::new(modern, [[0]])
  assert_eq(calibrate([samples], [modern.policy])[0].counts.deferred, 1)
  let registration = register_version(image, template, 1)
  let legacy = scan_registered(image, template, modern.policy, registration, 1)
  let journal = Sheet::new("offset", legacy).journal()
  guard journal is Object(fields) else { abort("expected journal fields") }
  fields.remove("recognition_version")
  let restored = resume_sheet(image, template, journal)
  assert_eq(restored.scan.readings[0].finding, Blank)
  let version_two = scan_registered(
    image,
    template,
    modern.policy,
    register_version(image, template, 2),
    2,
  )
  let v2_journal = Sheet::new("offset", version_two).journal()
  assert_eq(resume_sheet(image, template, v2_journal).scan.pending(), [0])
  let modern_journal = Sheet::new("offset", modern).journal()
  assert_eq(resume_sheet(image, template, modern_journal).scan.pending(), [0])
}

///|
test "corner search finds a page located entirely in the left half" {
  let (template, base) = test_sheet()
  let offset = simulate_capture(
    base,
    1750,
    1260,
    [point(24, 25), point(863, 25), point(863, 1212), point(24, 1212)],
    0,
    0,
    1U,
  )
  let result = scan(offset, template)
  assert_eq(result.readings[0].selected.to_owned(), [1])
  assert_eq(result.pending(), [1, 4])
}

///|
test "pilot uses local contrast across a shadow edge" {
  let (template, base) = test_sheet()
  let pixels = FixedArray::makei(PAGE_WIDTH * PAGE_HEIGHT, i => {
    let row = i / PAGE_WIDTH
    if row >= 80 && row < 130 && i % PAGE_WIDTH >= 420 {
      (base.pixels[i].to_int() * 42 / 255).to_byte()
    } else {
      base.pixels[i]
    }
  })
  let shaded = GrayImage::new(
    PAGE_WIDTH,
    PAGE_HEIGHT,
    Bytes::from_array(pixels[:]),
  )
  assert_eq(scan(shaded, template).readings[0].selected.to_owned(), [1])
}

///|
test "isolated dirt on two background patches does not trigger poor image" {
  let (template, base) = test_sheet()
  let center = template.bubble(0, 1)
  let pixels = FixedArray::makei(PAGE_WIDTH * PAGE_HEIGHT, i => {
    let dx = (i % PAGE_WIDTH - center.x.to_int()).abs()
    let dy = (i / PAGE_WIDTH - center.y.to_int()).abs()
    if dx <= 1 && dy >= 12 && dy <= 14 {
      b'\x05'
    } else {
      base.pixels[i]
    }
  })
  let dirty = GrayImage::new(
    PAGE_WIDTH,
    PAGE_HEIGHT,
    Bytes::from_array(pixels[:]),
  )
  let result = scan(dirty, template).readings[0]
  assert_eq(result.finding, Accepted)
  assert_eq(result.selected.to_owned(), [1])
}

///|
test "two matching pages require explicit corner selection" {
  let (template, base) = test_sheet()
  let width = PAGE_WIDTH * 2 + 20
  let height = PAGE_HEIGHT
  let pixels = FixedArray::makei(width * height, i => {
    let column = i % width
    if column < PAGE_WIDTH {
      base.pixel(column, i / width).to_byte()
    } else if column >= PAGE_WIDTH + 20 {
      base.pixel(column - PAGE_WIDTH - 20, i / width).to_byte()
    } else {
      b'\xff'
    }
  })
  let image = GrayImage::new(width, height, Bytes::from_array(pixels[:]))
  let message = try {
    ignore(scan(image, template))
    ""
  } catch {
    RegistrationFailed(message) => message
    error => raise error
  }
  assert_eq(message, "multiple plausible pages; select four corners manually")
  let manual = scan_corners(image, template, template_markers())
  assert_eq(manual.readings[0].selected.to_owned(), [1])
}
