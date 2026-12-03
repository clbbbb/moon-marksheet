///|
priv struct PgmCursor {
  input : Bytes
  mut offset : Int32
}

///|
fn pgm_space(value : Byte) -> Bool {
  value == b' ' ||
  value == b'\t' ||
  value == b'\n' ||
  value == b'\r' ||
  value == b'\x0b' ||
  value == b'\x0c'
}

///|
fn PgmCursor::skip_header_space(self : PgmCursor) -> Unit {
  while self.offset < self.input.length() {
    let next = self.input[self.offset]
    if pgm_space(next) {
      self.offset += 1
    } else if next == b'#' {
      while self.offset < self.input.length() &&
            self.input[self.offset] != b'\n' &&
            self.input[self.offset] != b'\r' {
        self.offset += 1
      }
    } else {
      break
    }
  }
}

///|
fn PgmCursor::natural(self : PgmCursor, limit : Int32) -> Int32 raise MarkError {
  self.skip_header_space()
  let from = self.offset
  let mut result = 0
  while self.offset < self.input.length() {
    let digit = self.input[self.offset].to_int() - 48
    if digit < 0 || digit > 9 {
      break
    }
    if result > limit / 10 || (result == limit / 10 && digit > limit % 10) {
      raise Unreadable("PGM number exceeds its supported range")
    }
    result = result * 10 + digit
    self.offset += 1
  }
  if self.offset == from {
    raise Unreadable("expected decimal number in PGM")
  }
  if self.offset < self.input.length() &&
    !pgm_space(self.input[self.offset]) &&
    self.input[self.offset] != b'#' {
    raise Unreadable("invalid PGM token separator")
  }
  result
}

///|
fn PgmCursor::binary_start(
  self : PgmCursor,
  expected : Int32,
) -> Unit raise MarkError {
  let at = self.offset
  if at >= self.input.length() || !pgm_space(self.input[at]) {
    raise Unreadable("missing PGM raster separator")
  }
  self.offset += 1
  if self.input[at] == b'\r' &&
    self.input.length() - self.offset == expected + 1 &&
    self.input[self.offset] == b'\n' {
    self.offset += 1
  }
  if self.input.length() - self.offset != expected {
    raise Unreadable("PGM raster length differs from dimensions")
  }
}

///|
pub fn read_pgm(input : Bytes) -> GrayImage raise MarkError {
  if input.length() < 3 ||
    input[0] != b'P' ||
    (input[1] != b'2' && input[1] != b'5') ||
    !pgm_space(input[2]) {
    raise Unreadable("expected a single P2 or P5 grayscale PGM image")
  }
  let cursor : PgmCursor = { input, offset: 2, }
  let width = cursor.natural(12000)
  let height = cursor.natural(12000)
  let maximum = cursor.natural(65535)
  let count = checked_pixels(width, height)
  if maximum == 0 {
    raise Unreadable("PGM maximum value must be positive")
  }
  let binary = input[1] == b'5'
  let stride = if maximum > 255 { 2 } else { 1 }
  if binary {
    cursor.binary_start(count * stride)
    if maximum == 255 {
      return GrayImage::new(width, height, input[cursor.offset:].to_owned())
    }
  }
  let output = FixedArray::make(count, b'\x00')
  for i in 0..<count {
    let value = if !binary {
      cursor.natural(maximum)
    } else {
      let at = cursor.offset + i * stride
      let first = input[at].to_int()
      if stride == 2 {
        first * 256 + input[at + 1].to_int()
      } else {
        first
      }
    }
    if value > maximum {
      raise Unreadable("PGM sample exceeds the declared maximum")
    }
    output[i] = ((value * 255 + maximum / 2) / maximum).to_byte()
  }
  if !binary {
    cursor.skip_header_space()
    if cursor.offset != input.length() {
      raise Unreadable("text PGM has extra data after the raster")
    }
  }
  GrayImage::new(width, height, Bytes::from_array(output[:]))
}

///|
pub fn GrayImage::pgm(self : GrayImage) -> Bytes {
  let header = "P5\n\{self.width} \{self.height}\n255\n"
  let output = Buffer()
  for character in header {
    output.write_byte(character.to_int().to_byte())
  }
  output.write_bytesview(self.pixels[:])
  output.to_bytes()
}
