///|
const SERIAL_Y : Int32 = 1091

///|
const SERIAL_MAX : Int32 = 999999

///|
fn serial_x(index : Int32) -> Int32 {
  151 + index * 18
}

///|
fn assert_serial(value : Int32) -> Unit raise MarkError {
  if value < 1 || value > SERIAL_MAX {
    raise Invalid("printed sheet serial must be between 1 and 999999")
  }
}

///|
fn serial_crc(value : UInt32) -> UInt32 {
  let mut crc = 0U
  for shift in [16, 8, 0] {
    crc = crc ^ ((value >> shift) & 255U)
    for _ in 0..<8 {
      let top = crc & 128U
      crc = ((crc << 1) & 255U) ^ (if top == 0U { 0U } else { 7U })
    }
  }
  crc
}

///|
fn serial_bit(serial : Int32, index : Int32) -> Bool {
  let raw = serial.reinterpret_as_uint()
  let packet = raw | (serial_crc(raw) << 20)
  match index {
    0 | 2 | 32 => true
    1 | 31 => false
    data => ((packet >> (data - 3)) & 1U) == 1U
  }
}

///|
fn append_serial_svg(out : StringBuilder, serial : Int32) -> Unit {
  for index in 0..<33 {
    if serial_bit(serial, index) {
      let x = serial_x(index) - 5
      out.write_string(
        "<rect x=\"\{x}\" y=\"\{SERIAL_Y - 5}\" width=\"11\" height=\"11\"/>\n",
      )
    }
  }
  out.write_string(
    "<text x=\"420\" y=\"1118\" text-anchor=\"middle\" font-size=\"13\">Sheet \{serial}</text>\n",
  )
}

///|
fn read_serial(
  image : GrayImage,
  registration : Registration,
) -> Int32? raise MarkError {
  let levels : Array[Double] = []
  for index in 0..<33 {
    let x = serial_x(index)
    guard patch_mean(image, registration.transform, point(x, SERIAL_Y), 2)
      is Some(level) &&
      patch_mean(image, registration.transform, point(x, SERIAL_Y - 9), 2)
      is Some(above) &&
      patch_mean(image, registration.transform, point(x, SERIAL_Y + 9), 2)
      is Some(below) else {
      raise RegistrationFailed("printed serial region lies outside the photo")
    }
    let paper = @cmp.maximum(1.0, (above + below) / 2.0)
    levels.push(clamp_unit((paper - level) / paper))
  }
  let dark = @cmp.minimum(levels[0], @cmp.minimum(levels[2], levels[32]))
  let light = @cmp.maximum(levels[1], levels[31])
  if dark - light < 0.25 {
    let mut maximum = 0.0
    for level in levels {
      maximum = @cmp.maximum(maximum, level)
    }
    if maximum < 0.18 {
      return None
    }
    raise RegistrationFailed("printed serial is unreadable or partly obscured")
  }
  let midpoint = (dark + light) / 2.0
  let margin = (dark - light) * 0.10
  let mut packet = 0U
  for bit in 0..<28 {
    let level = levels[bit + 3]
    if (midpoint - level).abs() < margin {
      raise RegistrationFailed("printed serial contains an ambiguous bit")
    }
    if level > midpoint {
      packet = packet | (1U << bit)
    }
  }
  let payload = packet & 1048575U
  let serial = payload.reinterpret_as_int()
  if serial < 1 || serial > SERIAL_MAX || packet >> 20 != serial_crc(payload) {
    raise RegistrationFailed("printed serial failed its checksum")
  }
  Some(serial)
}
