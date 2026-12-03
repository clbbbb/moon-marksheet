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
