///|
extern "js" fn read_regular(path : String, limit : Int32) -> Bytes? =
  #| (path, limit) => {
  #|   const fs = require("node:fs");
  #|   let fd;
  #|   try {
  #|     fd = fs.openSync(path, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK);
  #|     const stats = fs.fstatSync(fd);
  #|     if (!stats.isFile() || stats.size > limit) return undefined;
  #|     const bytes = Buffer.alloc(stats.size);
  #|     let offset = 0;
  #|     while (offset < bytes.length) {
  #|       const count = fs.readSync(fd, bytes, offset, bytes.length - offset);
  #|       if (!count) return undefined;
  #|       offset += count;
  #|     }
  #|     if (fs.fstatSync(fd).size !== stats.size) return undefined;
  #|     return bytes;
  #|   } catch (_) {
  #|     return undefined;
  #|   } finally {
  #|     if (fd !== undefined) fs.closeSync(fd);
  #|   }
  #| }

///|
extern "js" fn emit_bytes(bytes : Bytes) -> Unit =
  #| bytes => { process.stdout.write(bytes); }

///|
extern "js" fn print(text : String) -> Unit =
  #| text => { process.stdout.write(text); }

///|
extern "js" fn output_error(message : String, status : Int32) -> Unit =
  #| (message, status) => { process.stderr.write(message + "\n"); process.exitCode = status; }

///|
extern "js" fn record_path(manifest : String, child : String) -> String? =
  #| (manifest, child) => {
  #|   const fs = require("node:fs");
  #|   const path = require("node:path");
  #|   if (!child || path.isAbsolute(child) || path.win32.isAbsolute(child)) return undefined;
  #|   try {
  #|     const root = path.dirname(fs.realpathSync(manifest));
  #|     const resolved = fs.realpathSync(path.resolve(root, child));
  #|     const relative = path.relative(root, resolved);
  #|     if (!relative || relative === ".." || relative.startsWith(".." + path.sep) ||
  #|       path.isAbsolute(relative)) return undefined;
  #|     return resolved;
  #|   } catch (_) {
  #|     return undefined;
  #|   }
  #| }

///|
fn load(path : String, limit : Int32) -> Bytes raise @marks.MarkError {
  guard read_regular(path, limit) is Some(bytes) else {
    raise @marks.Unreadable(
      "could not read a regular input file within the size limit: \{path}",
    )
  }
  bytes
}

///|
fn read_json(path : String) -> Json raise @marks.MarkError {
  let bytes = load(path, 8000000)
  let text = @utf8.decode(bytes[:]) catch {
    _ => raise @marks.Unreadable("input JSON must be UTF-8")
  }
  @marks.parse_json(text)
}

///|
fn read_image(path : String) -> @marks.GrayImage raise @marks.MarkError {
  @marks.read_pgm(load(path, 32000000))
}

///|
fn read_template(path : String) -> @marks.Template raise @marks.MarkError {
  @marks.Template::from_json(read_json(path))
}

///|
fn read_int(input : String) -> Int32 raise @marks.MarkError {
  @string.parse_int(input[:]) catch {
    _ => raise @marks.Invalid("expected a decimal integer: \{input}")
  }
}

///|
fn locate(manifest : String, child : String) -> String raise @marks.MarkError {
  guard record_path(manifest, child) is Some(path) else {
    raise @marks.Invalid(
      "manifest entry must reference an existing file inside its directory",
    )
  }
  path
}
