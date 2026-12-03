import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";

const base = new URL("./", import.meta.url);
const files = new Map([
  ["/", ["index.html", "text/html; charset=utf-8"]],
  ["/style.css", ["style.css", "text/css; charset=utf-8"]],
  ["/app.mjs", ["app.mjs", "text/javascript; charset=utf-8"]],
  ["/engine.mjs", ["../_build/js/debug/build/browser/browser.js", "text/javascript; charset=utf-8"]],
]);
const port = Number(process.argv[2] ?? 4173);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("Invalid HTTP port");

createServer(async (req, res) => {
  res.setHeader("Cache-Control", "no-store");
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("Content-Security-Policy", "default-src 'self'; img-src 'self' blob:; object-src 'none'; base-uri 'none'");
  const entry = files.get(req.url);
  if (!entry || req.method !== "GET") {
    res.writeHead(entry ? 405 : 404).end();
    return;
  }
  try {
    const body = await readFile(fileURLToPath(new URL(entry[0], base)));
    res.writeHead(200, { "Content-Type": entry[1] }).end(body);
  } catch {
    res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" })
      .end("Build MoonMarkSheet first with moon build --target js.");
  }
}).listen(port, "127.0.0.1", () => console.log(`MoonMarkSheet: http://127.0.0.1:${port}`));
