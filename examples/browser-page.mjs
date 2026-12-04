// Optional end-to-end check using a locally installed Chromium or Edge.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtemp, readFile, writeFile } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as pause } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const executable = process.env.MARKSHEET_BROWSER;
assert.ok(executable, "Set MARKSHEET_BROWSER to a Chromium or Edge executable");
const cwd = fileURLToPath(new URL("../", import.meta.url));
const profile = await mkdtemp(join(tmpdir(), "marksheet-browser-"));
const probe = createServer();
await new Promise((resolve) => probe.listen(0, "127.0.0.1", resolve));
const port = probe.address().port;
await new Promise((resolve) => probe.close(resolve));
const origin = `http://127.0.0.1:${port}`;
const website = spawn(process.execPath, ["web/serve.mjs", String(port)], {
  cwd, windowsHide: true, stdio: "ignore",
});
const chrome = spawn(executable, [
  "--headless", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
  "--remote-debugging-port=0", "--remote-allow-origins=*",
  `--user-data-dir=${profile}`, "--window-size=1180,920", "about:blank",
], { windowsHide: true, stdio: "ignore" });

async function waitFor(fn, label) {
  let problem;
  for (let attempt = 0; attempt < 100; attempt += 1) {
    try {
      const result = await fn();
      if (result) return result;
    } catch (error) { problem = error; }
    await pause(120);
  }
  throw new Error(`Timeout waiting for ${label}`, { cause: problem });
}

let socket;
const waiting = new Map();
let sequence = 0;
const failures = [];
function cdp(method, params = {}) {
  const id = ++sequence;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      waiting.delete(id);
      reject(new Error(`DevTools request timed out: ${method}`));
    }, 12000);
    waiting.set(id, { resolve, reject, timer });
    socket.send(JSON.stringify({ id, method, params }));
  });
}

async function evaluate(expression) {
  const result = await cdp("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
  if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description);
  return result.result.value;
}

try {
  await waitFor(async () => (await fetch(origin)).ok, "local site");
  const debugPort = await waitFor(async () => {
    const file = await readFile(join(profile, "DevToolsActivePort"), "utf8");
    return file.split("\n")[0];
  }, "browser port");
  const endpoints = await (await fetch(`http://127.0.0.1:${debugPort}/json/list`)).json();
  socket = new WebSocket(endpoints.find((page) => page.type === "page").webSocketDebuggerUrl);
  await new Promise((resolve, reject) => {
    socket.addEventListener("open", resolve, { once: true });
    socket.addEventListener("error", reject, { once: true });
  });
  socket.addEventListener("message", ({ data }) => {
    const { id, result, error, method, params } = JSON.parse(data);
    if (method === "Runtime.exceptionThrown") failures.push(params.exceptionDetails.text);
    const pending = waiting.get(id);
    if (!pending) return;
    waiting.delete(id);
    clearTimeout(pending.timer);
    if (error) pending.reject(new Error(error.message));
    else pending.resolve(result);
  });
  await cdp("Runtime.enable");
  await cdp("Page.enable");
  await cdp("Page.navigate", { url: origin });
  await waitFor(() => evaluate('document.querySelector("#active-template")?.textContent.includes("12")'), "MoonBit engine");

  // Import a PNG through the actual image picker, including browser decoding.
  await evaluate(`(async () => {
    const engine = await import("/engine.mjs");
    const config = JSON.stringify(JSON.parse(engine.make_template("随堂练习", 12, 4, 1)).value);
    let pgm;
    engine.make_demo(config, bytes => { pgm = bytes; });
    const start = pgm.indexOf(10, pgm.indexOf(10, pgm.indexOf(10) + 1) + 1) + 1;
    const canvas = document.createElement("canvas");
    canvas.width = 840;
    canvas.height = 1188;
    const context = canvas.getContext("2d");
    const image = context.createImageData(840, 1188);
    for (let i = 0; i < image.data.length; i += 4) {
      const g = pgm[start + i / 4];
      image.data.set([g, g, g, 255], i);
    }
    context.putImageData(image, 0, 0);
    const png = await new Promise(resolve => canvas.toBlob(resolve, "image/png"));
    const files = new DataTransfer();
    files.items.add(new File([png], "fixture.png", { type: "image/png" }));
    const input = document.querySelector("#images");
    input.files = files.files;
    input.dispatchEvent(new Event("change"));
  })()`);
  await waitFor(() => evaluate('document.querySelector("#summary").textContent.includes("3 题待复核")'), "three queued questions");
  assert.equal(await evaluate('document.querySelectorAll("#options-grid canvas").length'), 4);
  const snapshot = await cdp("Page.captureScreenshot", { format: "png" });
  await writeFile(join(profile, "review.png"), Buffer.from(snapshot.data, "base64"));
  assert.equal(await evaluate('document.querySelector("#export-batch").disabled'), true);
  for (let index = 0; index < 3; index += 1) {
    await evaluate('document.querySelector("#confirm").click()');
    const remaining = 2 - index;
    assert.ok(await evaluate(`document.querySelector("#summary").textContent.includes("${remaining} 题待复核")`));
  }
  assert.equal(await evaluate('document.querySelector("#export-batch").disabled'), false);
  await cdp("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: profile });
  await evaluate('document.querySelector("#export-batch").click()');
  const csv = await waitFor(() => readFile(join(profile, "marksheet-batch.csv"), "utf8"), "CSV download");
  assert.match(csv, /fixture,1,answered|"fixture",1,answered/);
  assert.equal(csv.trimEnd().split("\r\n").length, 13);
  assert.equal((csv.match(/,manual,/g) ?? []).length, 3);
  // Archive the reviewed page, then reload the document and restore it.
  await evaluate('window.confirm = () => true; document.querySelector("#save-batch").click()');
  await waitFor(() => evaluate('document.querySelector("#status").textContent.includes("已保存")'), "batch archive");
  await cdp("Page.reload");
  await waitFor(() => evaluate('document.querySelector("#active-template")?.textContent.includes("12")'), "page reload");
  await evaluate('document.querySelector("#restore-batch").click()');
  await waitFor(() => evaluate('document.querySelector("#summary").textContent.includes("fixture · 12 题 · 0 题待复核")'), "batch restore");
  await evaluate(`(() => {
    const answers = Array.from({ length: 12 }, (_, index) => [index % 4]);
    const keys = new DataTransfer();
    keys.items.add(new File([JSON.stringify({ version: 1, answers, points: Array(12).fill(1) })], "key.json"));
    const input = document.querySelector("#grade-key");
    input.files = keys.files;
    input.dispatchEvent(new Event("change"));
  })()`);
  const grades = JSON.parse(await waitFor(() => readFile(join(profile, "marksheet-grades.json"), "utf8"), "grade download"));
  assert.equal(grades.grades[0].sheet_id, "fixture");
  assert.equal(grades.grades[0].maximum, 12);
  assert.equal(grades.grades[0].points, 10);
  assert.equal(grades.questions[2].unanswered, 1);
  // Erase one corner square so that automatic registration cannot recover it.
  await evaluate(`(async () => {
    const engine = await import("/engine.mjs");
    const title = document.querySelector("#title").value;
    const config = JSON.stringify(JSON.parse(engine.make_template(title, 12, 4, 1)).value);
    let pgm;
    engine.make_demo(config, bytes => { pgm = bytes; });
    const start = pgm.indexOf(10, pgm.indexOf(10, pgm.indexOf(10) + 1) + 1) + 1;
    for (let row = 33; row <= 68; row++) pgm.fill(255, start + row * 840 + 33, start + row * 840 + 69);
    const files = new DataTransfer();
    files.items.add(new File([pgm], "manual.pgm"));
    const input = document.querySelector("#images");
    input.files = files.files;
    input.dispatchEvent(new Event("change"));
  })()`);
  await waitFor(() => evaluate('document.querySelector("#corner-dialog").open'), "manual corner dialog");
  await evaluate(`(() => {
    const preview = document.querySelector("#corner-preview");
    const rect = preview.getBoundingClientRect();
    for (const [x, y] of [[51, 51], [788, 51], [788, 1136], [51, 1136]]) {
      preview.dispatchEvent(new MouseEvent("click", {
        clientX: rect.left + x * rect.width / 840,
        clientY: rect.top + y * rect.height / 1188,
      }));
    }
    document.querySelector("#corner-apply").click();
  })()`);
  try {
    await waitFor(() => evaluate('document.querySelector("#summary").textContent.startsWith("manual · 12 题")'), "manual recovery");
  } catch (error) {
    console.error(await evaluate(`["#summary", "#corner-status", "#status"].map(id => document.querySelector(id).textContent)`));
    throw error;
  }
  assert.deepEqual(failures, []);
  console.log(`Browser PNG import, review, CSV, batch restore, grading and manual recovery passed. Screenshot: ${join(profile, "review.png")}`);
} finally {
  socket?.close();
  chrome.kill();
  website.kill();
}
