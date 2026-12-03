///|
test "numbered sheets decode independently of filename and expose CSV metadata" {
  let template = Template::uniform("Batch identifiers", 2, 4, 1)
  assert_true(template.numbered_svg(825).contains("Sheet 825"))
  assert_false(template.svg().contains("Sheet 825"))
  let first = render_fixture(template, [Ink::solid(0, 1)], serial=Some(825))
  let second = simulate_capture(
    first,
    900,
    1250,
    [point(42, 30), point(849, 52), point(831, 1205), point(69, 1179)],
    95,
    5,
    421U,
  )
  let original = scan(first, template)
  let distorted = scan(second, template)
  assert_eq(original.printed_serial, Some(825))
  assert_eq(distorted.printed_serial, Some(825))
  assert_true(original.image_fingerprint != distorted.image_fingerprint)
  let batch = Batch::new(template)
  let first_sheet = Sheet::new("photo", original)
  batch.add(first_sheet)
  let duplicate = Sheet::new("different photo", distorted)
  let rejected = try {
    batch.add(duplicate)
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(rejected)
  assert_true(batch.csv().contains(",825\r\n"))
  assert_true(batch.remove("photo"))
  batch.add(duplicate)
  assert_eq(batch.ids(), ["different photo"])
}

///|
test "serial extremes and absent serials remain distinct" {
  let template = Template::uniform("Bounds", 1, 2, 1)
  let absent = render_fixture(template, [])
  assert_eq(scan(absent, template).printed_serial, None)
  for serial in [1, 999999] {
    let image = render_fixture(
      template,
      [Ink::solid(0, 1)],
      serial=Some(serial),
    )
    assert_eq(scan(image, template).printed_serial, Some(serial))
  }
  for serial in [-1, 0, 1000000] {
    let rejected = try {
      ignore(template.numbered_svg(serial))
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "one flipped serial tile fails CRC instead of silently changing identity" {
  let template = Template::uniform("Checksum Form", 1, 2, 1)
  let image = render_fixture(template, [], serial=Some(450))
  let pixels = FixedArray::makei(image.pixels.length(), i => image.pixels[i])
  let column = serial_x(9)
  let new_level = if serial_bit(450, 9) { b'\xff' } else { b'\x08' }
  for row in (SERIAL_Y - 5)..<(SERIAL_Y + 6) {
    for x in (column - 5)..<(column + 6) {
      pixels[row * image.width + x] = new_level
    }
  }
  let changed = GrayImage::new(
    image.width,
    image.height,
    Bytes::from_array(pixels[:]),
  )
  let error = try {
    ignore(scan(changed, template))
    ""
  } catch {
    RegistrationFailed(message) => message
    _ => ""
  }
  assert_true(error.contains("checksum"))
}
