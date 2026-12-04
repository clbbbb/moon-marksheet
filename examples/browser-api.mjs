import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import * as engine from "../_build/js/debug/build/browser/browser.js";

function value(payload) {
  const result = JSON.parse(payload);
  assert.equal(result.ok, true, result.error);
  return result.value;
}

const template = JSON.stringify(value(engine.make_template("API showcase", 8, 4, 1)));
assert.match(value(engine.template_svg(template)), /<svg/);
assert.match(value(engine.numbered_svg(template, 617)), /Sheet 617/);
assert.equal(JSON.parse(engine.numbered_svg(template, 0)).ok, false);

let pixels;
value(engine.make_demo(template, (data) => { pixels = data; }));
assert.ok(pixels instanceof Uint8Array);
const firstNewline = pixels.indexOf(10);
const secondNewline = pixels.indexOf(10, firstNewline + 1);
const thirdNewline = pixels.indexOf(10, secondNewline + 1);
const [width, height] = new TextDecoder().decode(
  pixels.subarray(firstNewline + 1, secondNewline),
).split(" ").map(Number);
const rgba = new Uint8Array(width * height * 4);
for (let i = 0; i < width * height; i++) {
  const gray = pixels[thirdNewline + 1 + i];
  rgba.set([gray, gray, gray, 255], i * 4);
}

let first;
let second;
value(engine.open_pgm(pixels, template, "fixture",
  (handle) => { first = handle; }));
value(engine.open_rgba(width, height, rgba, template, "fixture",
  (handle) => { second = handle; }));
assert.equal(engine.sheet_fingerprint(first), engine.sheet_fingerprint(second));
assert.ok(engine.sheet_fingerprint(first).length >= 16);
const report = value(engine.sheet_json(first));
assert.deepEqual(report, value(engine.sheet_json(second)));
assert.deepEqual(report.pending, [0, 5]);
assert.equal(JSON.parse(engine.sheet_csv(first, false)).category, "review");
assert.match(value(engine.sheet_csv(first, true)), /,pending,/);

let crop;
value(engine.sheet_crop(first, 0, 0, (width, height, data) => {
  crop = { width, height, data };
}));
assert.equal(crop.width * crop.height, crop.data.length);
assert.ok(crop.data.includes(30));
assert.equal(JSON.parse(engine.sheet_crop(first, 0, 9, () => {})).ok, false);

const select = (option) => JSON.stringify({ action: "choose", options: [option] });
const revised = value(engine.sheet_review(first, 0, select(0), "Confirmed A", 0));
assert.deepEqual(revised.pending, [5]);
assert.equal(JSON.parse(engine.sheet_review(first, 5, select(0), "Stale", 0)).category, "review");
const final = value(engine.sheet_review(first, 5, select(1), "Confirmed B", 1));
assert.deepEqual(final.pending, []);
assert.match(value(engine.sheet_csv(first, false)), /,manual,/);
let restored;
const reloaded = value(engine.sheet_restore(second, JSON.stringify(final.journal),
  (handle) => { restored = handle; }));
assert.deepEqual(reloaded.journal, final.journal);
assert.deepEqual(reloaded.answers, final.answers);
assert.deepEqual(value(engine.sheet_reset(restored, 0, 2)).pending, [0]);
assert.deepEqual(value(engine.sheet_json(first)).pending, []);
const key = JSON.stringify({
  version: 1,
  answers: Array.from({ length: 8 }, (_, index) => [index % 4]),
  points: Array(8).fill(1),
});
const grade = value(engine.sheet_grade(first, key));
const scratch = mkdtempSync(join(tmpdir(), "marksheet-grade-"));
try {
  writeFileSync(join(scratch, "fixture.pgm"), engine.sheet_pgm(first));
  writeFileSync(join(scratch, "review.json"), JSON.stringify(final.journal));
  writeFileSync(join(scratch, "template.json"), template);
  writeFileSync(join(scratch, "key.json"), key);
  writeFileSync(join(scratch, "manifest.json"), JSON.stringify({
    version: 1, sheets: [{ id: "fixture", image: "fixture.pgm", journal: "review.json" }],
  }));
  const cli = fileURLToPath(new URL("../_build/js/debug/build/cmd/main/main.js", import.meta.url));
  const cliGrades = JSON.parse(execFileSync(process.execPath, [
    cli, "grade", join(scratch, "template.json"), join(scratch, "manifest.json"),
    join(scratch, "key.json"), "json",
  ], { encoding: "utf8" }));
  assert.deepEqual(cliGrades, [grade]);
  let recovered;
  const reopened = value(engine.restore_pgm(engine.sheet_pgm(first), template,
    JSON.stringify(final.journal), (handle) => { recovered = handle; }));
  assert.deepEqual(reopened, final);
  assert.deepEqual(value(engine.sheet_grade(recovered, key)), grade);
} finally {
  rmSync(scratch, { recursive: true });
}
console.log("Browser binding: import, archive restore, and CLI grading parity passed.");
