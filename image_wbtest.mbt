///|
test "PGM comments and scaled P2 samples" {
  let image = read_pgm(b"P2\n# heading\n3 2\n15\n0 3 15\n# line\n5 10 15\n")
  assert_eq(image.width, 3)
  assert_eq(image.height, 2)
  assert_eq(image.pixels, b"\x00\x33\xff\x55\xaa\xff")
  assert_eq(read_pgm(image.pgm()).pixels, image.pixels)
}

///|
test "PGM P5 preserves leading raster bytes that resemble header syntax" {
  let image = read_pgm(b"P5\n4 1\n255\n\x20\x23\x0a\x00")
  assert_eq(image.pixels, b"\x20\x23\x0a\x00")
  let image = read_pgm(b"P5\r\n2 1\r\n255\r\n\x0a\x20")
  assert_eq(image.pixels, b"\x0a\x20")
  let image = read_pgm(b"P5\n2 1\n255\r\x0a\x20")
  assert_eq(image.pixels, b"\x0a\x20")
}

///|
test "PGM P5 scales big-endian 16-bit and reduced maximums" {
  let image = read_pgm(b"P5\n4 1\n1023\n\x00\x00\x01\x00\x02\x00\x03\xff")
  assert_eq(image.pixels, b"\x00\x40\x80\xff")
  let reduced = read_pgm(b"P5\n3 1\n5\n\x01\x03\x05")
  assert_eq(reduced.pixels, b"\x33\x99\xff")
}

///|
test "malformed PGM input fails without partial images" {
  for
    input in [
      b"", b"P6\n1 1\n255\n\x00\x00\x00", b"P2 1 1 0 0", b"P2 1 1 255 12x", b"P2 1 1 255 12 0",
      b"P2 0 1 255", b"P2 9999999999999999 1 255", b"P2 10000 12000 255", b"P5 1 1 15\n\xff",
      b"P5 1 1 255", b"P5 1 1 255\n", b"P5 1 1 255\n\x00\x00", b"P5 1 1 65535\n\x00",
    ] {
    let rejected = try {
      ignore(read_pgm(input))
      false
    } catch {
      Invalid(_) | Unreadable(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "RGBA channels map to luminance and alpha composites over paper" {
  let input = b"\x00\x00\x00\x00\x00\x00\x00\x80\xff\x00\x00\xff\x00\xff\x00\xff\x00\x00\xff\xff"
  let image = GrayImage::from_rgba(5, 1, input)
  assert_eq(image.pixels, b"\xff\x7f\x4d\x95\x1d")
  assert_eq(image.get(4, 0), Some(29))
  assert_eq(image.get(5, 0), None)
  assert_eq(image.get(-1, 0), None)
}

///|
test "crop copies rows and interpolation uses four neighbors" {
  let image = GrayImage::new(3, 3, b"\x00\x10\x20\x30\x40\x50\x60\x70\x80")
  assert_eq(image.crop(1, 1, 2, 2).pixels, b"\x40\x50\x70\x80")
  assert_eq(image.interpolate(1.5, 1.5), Some(96.0))
  assert_eq(image.interpolate(2.0, 2.0), Some(128.0))
  assert_eq(image.interpolate(2.1, 2.0), None)
  let rejected = try {
    ignore(image.crop(2, 2, 2, 1))
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(rejected)
}

///|
test "template round-trip retains ordering, markup and heterogeneous question types" {
  let model = Template::new("A & B <数学>", [
    { options: 2, max_marks: 1, },
    { options: 8, max_marks: 3, },
    { options: 3, max_marks: 2, },
  ])
  let again = Template::from_json(parse_json(model.json().stringify()))
  assert_true(same_template(model, again))
  assert_eq(model.signature, again.signature)
  assert_true(model.svg().contains("A &amp; B &lt;数学&gt;"))
  assert_true(model.svg().contains("width=\"210mm\" height=\"297mm\""))
  assert_eq(model.bubble(0, 0), point(135, 168))
  assert_eq(model.bubble(2, 2), point(583, 168))
}

///|
test "template JSON rejects duplicate keys, unsupported versions and numeric coercion" {
  for
    text in [
      "{\"version\":1,\"version\":1,\"title\":\"X\",\"questions\":[]}", "{\"version\":2,\"title\":\"X\",\"questions\":[]}",
      "{\"version\":1,\"title\":\"X\",\"questions\":[{\"options\":4.2,\"max_marks\":1}]}",
      "{\"version\":1,\"title\":\"X\",\"questions\":[{\"options\":4,\"max_marks\":5}]}",
      "{\"version\":1,\"title\":\"X\",\"questions\":[{\"options\":1,\"max_marks\":1}]}",
    ] {
    let rejected = try {
      ignore(Template::from_json(parse_json(text)))
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "image and crop errors leave a valid input unchanged" {
  let image = GrayImage::new(2, 2, b"\x01\x02\x03\x04")
  for
    (width, height, gray) in [
      (2, 2, b"\x00"),
      (0, 1, b""),
      (-10, -10, b""),
      (12000, 12000, b""),
    ] {
    let invalid = try {
      ignore(GrayImage::new(width, height, gray))
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(invalid)
  }
  for
    (x, y, width, height) in [
      (-1, 0, 1, 1),
      (0, -1, 1, 1),
      (0, 0, 0, 2),
      (2147483647, 0, 1, 1),
      (1, 1, 2, 1),
    ] {
    let invalid = try {
      ignore(image.crop(x, y, width, height))
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(invalid)
  }
  assert_eq(image.crop(0, 0, 2, 2).pixels, image.pixels)
}

///|
test "policy JSON bounds reject invalid ranges and round-trip explicit values" {
  let standard = DetectionPolicy::standard()
  for
    (possible, filled, paper, ring) in [
      (-0.1, 0.4, 90.0, 0.1),
      (0.4, 0.4, 90.0, 0.1),
      (0.1, 1.1, 90.0, 0.1),
      (0.1, 0.4, 256.0, 0.1),
      (0.1, 0.4, 90.0, -0.1),
    ] {
    let invalid = try {
      ignore(DetectionPolicy::new(possible, filled, paper, ring))
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(invalid)
  }
  let loaded = DetectionPolicy::from_json(
    parse_json(standard.json().stringify()),
  )
  assert_eq(loaded.possible, standard.possible)
  assert_eq(loaded.filled, standard.filled)
  assert_eq(loaded.minimum_paper, standard.minimum_paper)
  assert_eq(loaded.minimum_ring, standard.minimum_ring)
}
