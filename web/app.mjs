import * as engine from "./engine.mjs";

const byId = (id) => document.getElementById(id);
const sheets = new Map();
const fingerprints = new Set();
const labels = {
  accepted: "已识别", blank: "空白", ambiguous: "疑似浅涂",
  too_many: "选项超限", poor_image: "图像不清",
};
const MAX_PAGES = 40;
const MAX_BYTES = 32 * 1024 * 1024;
let config;
let activeId = null;
let activeQuestion = null;
let importing = false;

function result(response) {
  const decoded = JSON.parse(response);
  if (!decoded.ok) {
    const error = new Error(decoded.error);
    error.category = decoded.category;
    throw error;
  }
  return decoded.value;
}

function say(message, error = false) {
  const status = byId("status");
  status.dataset.error = String(error);
  status.textContent = message;
}

function safe(callback) {
  return async (event) => {
    try { await callback(event); }
    catch (error) { say(error.message ?? String(error), true); }
  };
}

function value(id) { return byId(id).value; }
function selectedEntry() { return sheets.get(activeId); }

function templateFromForm() {
  const template = result(engine.make_template(
    value("title"), Number(value("questions")), Number(value("options")),
    Number(value("max-marks")),
  ));
  if (sheets.size && JSON.stringify(template) !== config) {
    throw new Error("请先保存复核记录并移除当前批次，之后再更新模板。");
  }
  config = JSON.stringify(template);
  byId("active-template").textContent = `${template.title} · ${template.questions.length} 题`;
}

function download(name, contents, type) {
  const url = URL.createObjectURL(new Blob([contents], { type }));
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}

function button(label, click, current = false) {
  const element = document.createElement("button");
  element.type = "button";
  element.className = "secondary";
  element.textContent = label;
  if (current) element.setAttribute("aria-current", "true");
  element.addEventListener("click", click);
  return element;
}

function idFromName(name) {
  const cleaned = name.replace(/\.[^.]+$/, "").replace(/[\u0000-\u001f\u007f]/g, "").slice(0, 110) || "表单";
  let id = cleaned;
  for (let copy = 2; sheets.has(id); copy += 1) id = `${cleaned} (${copy})`;
  return id;
}

function store(id, handle) {
  if (sheets.size >= MAX_PAGES) throw new Error(`浏览器批次最多保留 ${MAX_PAGES} 张。`);
  const entry = batchEntry(handle, sheets, fingerprints);
  fingerprints.add(entry.fingerprint);
  sheets.set(id, entry);
  activeId = id;
  activeQuestion = null;
  redraw();
}

function batchEntry(handle, pages, seen) {
  const fingerprint = engine.sheet_fingerprint(handle);
  if (seen.has(fingerprint)) throw new Error("这张图已经在批次里。");
  const report = result(engine.sheet_json(handle));
  const serial = report.scan.printed_serial;
  if (serial !== null && [...pages.values()].some((entry) => entry.report.scan.printed_serial === serial)) {
    throw new Error(`编号为 ${serial} 的表单已经在批次里。`);
  }
  return { handle, fingerprint, report };
}

async function readImage(file, template) {
  if (file.size > MAX_BYTES) throw new Error("文件超过 32 MiB。");
  const id = idFromName(file.name);
  let capture;
  const prepared = (image, width, height, pixels) => { capture = { image, width, height, pixels }; };
  if (/\.pgm$/i.test(file.name)) {
    const bytes = new Uint8Array(await file.arrayBuffer());
    result(engine.prepare_pgm(bytes, prepared));
  } else {
    if (!["image/jpeg", "image/png", "image/webp"].includes(file.type)) {
      throw new Error("仅支持 JPEG、PNG、WebP 或 PGM。");
    }
    const bitmap = await createImageBitmap(file);
    try {
      const maxSide = Math.max(bitmap.width, bitmap.height);
      const scale = Math.min(1, 2600 / maxSide);
      const canvas = document.createElement("canvas");
      canvas.width = Math.max(1, Math.round(bitmap.width * scale));
      canvas.height = Math.max(1, Math.round(bitmap.height * scale));
      const context = canvas.getContext("2d", { willReadFrequently: true });
      context.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      const image = context.getImageData(0, 0, canvas.width, canvas.height);
      const bytes = new Uint8Array(image.data.buffer, image.data.byteOffset, image.data.byteLength);
      result(engine.prepare_rgba(image.width, image.height, bytes, prepared));
    } finally {
      bitmap.close();
    }
  }
  let handle;
  const open = (corners) => {
    result(engine.open_capture(capture.image, template, id, corners, (opened) => { handle = opened; }));
    return handle;
  };
  try {
    return { id, handle: open("") };
  } catch (error) {
    if (error.category !== "registration") throw error;
    const recovered = await pickCorners(capture, open, error.message);
    return recovered ? { id, handle: recovered } : null;
  }
}

function pickCorners(capture, open, reason) {
  const dialog = byId("corner-dialog");
  const canvas = byId("corner-preview");
  const status = byId("corner-status");
  const apply = byId("corner-apply");
  const reset = byId("corner-reset");
  const cancel = byId("corner-cancel");
  const scale = Math.min(1, 900 / Math.max(capture.width, capture.height));
  canvas.width = Math.max(1, Math.round(capture.width * scale));
  canvas.height = Math.max(1, Math.round(capture.height * scale));
  const ctx = canvas.getContext("2d");
  const background = ctx.createImageData(canvas.width, canvas.height);
  for (let y = 0; y < canvas.height; y += 1) {
    for (let x = 0; x < canvas.width; x += 1) {
      const gray = capture.pixels[Math.floor(y * capture.height / canvas.height) * capture.width +
        Math.floor(x * capture.width / canvas.width)];
      background.data.set([gray, gray, gray, 255], (y * canvas.width + x) * 4);
    }
  }
  const corners = [];
  const names = ["左上", "右上", "右下", "左下"];
  const draw = () => {
    ctx.putImageData(background, 0, 0);
    ctx.font = "bold 17px sans-serif";
    ctx.fillStyle = "#b0003a";
    corners.forEach(({ x, y }, index) => {
      const px = x * canvas.width / capture.width;
      const py = y * canvas.height / capture.height;
      ctx.beginPath();
      ctx.arc(px, py, 4, 0, 2 * Math.PI);
      ctx.fill();
      ctx.fillText(String(index + 1), px + 6, py - 6);
    });
    apply.disabled = corners.length !== 4;
    status.textContent = corners.length === 4
      ? "四角已选齐，可以应用。"
      : `${reason}。请按印刷模板方向选取${names[corners.length]}方块中心。`;
  };
  return new Promise((resolve) => {
    const events = new AbortController();
    const options = { signal: events.signal };
    let handle = null;
    canvas.addEventListener("click", (event) => {
      if (corners.length === 4) return;
      const bounds = canvas.getBoundingClientRect();
      corners.push({
        x: (event.clientX - bounds.left) * capture.width / bounds.width,
        y: (event.clientY - bounds.top) * capture.height / bounds.height,
      });
      draw();
    }, options);
    reset.addEventListener("click", () => { corners.length = 0; draw(); }, options);
    cancel.addEventListener("click", () => dialog.close(), options);
    apply.addEventListener("click", () => {
      try {
        handle = open(JSON.stringify(corners));
        dialog.close();
      } catch (error) {
        status.textContent = error.message;
      }
    }, options);
    dialog.addEventListener("close", () => {
      events.abort();
      canvas.width = 1;
      canvas.height = 1;
      resolve(handle);
    }, options);
    draw();
    dialog.showModal();
  });
}

function renderSheets() {
  const list = byId("sheets");
  list.replaceChildren();
  for (const [id, entry] of sheets) {
    const row = document.createElement("li");
    const serial = entry.report.scan.printed_serial;
    const suffix = serial === null ? "" : ` #${serial}`;
    const label = `${id}${suffix} · ${entry.report.pending.length} 待复核`;
    row.append(button(label, () => {
      activeId = id;
      activeQuestion = null;
      redraw();
    }, id === activeId));
    list.append(row);
  }
  if (activeId !== null) {
    const row = document.createElement("li");
    const remove = button("移除当前表单", () => {
      const entry = selectedEntry();
      if (!entry) return;
      if (entry.report.journal.events.length && !window.confirm("移除后，未下载的复核记录将丢失。继续吗？")) return;
      fingerprints.delete(entry.fingerprint);
      sheets.delete(activeId);
      activeId = sheets.keys().next().value ?? null;
      activeQuestion = null;
      redraw();
    });
    remove.id = "sheet-remove";
    row.append(remove);
    list.append(row);
  }
  const incomplete = !sheets.size || [...sheets.values()].some((page) => page.report.pending.length);
  byId("export-batch").disabled = incomplete;
  byId("grade-key").disabled = incomplete;
  byId("save-batch").disabled = !sheets.size;
}

function canvasFor(entry, index, option) {
  const canvas = document.createElement("canvas");
  canvas.setAttribute("role", "img");
  canvas.setAttribute("aria-label", `${String.fromCharCode(65 + option)} 选项的原图裁剪`);
  result(engine.sheet_crop(entry.handle, index, option, (width, height, gray) => {
    canvas.width = width;
    canvas.height = height;
    const ctx = canvas.getContext("2d");
    const color = ctx.createImageData(width, height);
    gray.forEach((v, i) => {
      color.data.set([v, v, v, 255], i * 4);
    });
    ctx.putImageData(color, 0, 0);
  }));
  return canvas;
}

function renderEvidence(entry, index) {
  byId("evidence").hidden = index === null;
  if (index === null) return;
  const reading = entry.report.scan.readings[index];
  const answer = entry.report.answers[index];
  const selected = answer.manual ? answer.outcome.selected ?? [] : reading.selected;
  byId("evidence-title").textContent = `第 ${index + 1} 题 · ${labels[reading.finding]}`;
  byId("note").value = answer.manual?.note ?? "核对原图";
  byId("reset").disabled = !answer.manual;
  const grid = byId("options-grid");
  grid.replaceChildren();
  for (const bubble of reading.bubbles) {
    const card = document.createElement("div");
    card.className = "option";
    const label = document.createElement("label");
    const input = document.createElement("input");
    input.type = "checkbox";
    input.value = String(bubble.option);
    input.checked = selected.includes(bubble.option);
    const letter = String.fromCharCode(65 + bubble.option);
    label.append(input, ` ${letter} · 涂黑度 ${Math.round(100 * bubble.score)}%`);
    card.append(canvasFor(entry, index, bubble.option), label);
    grid.append(card);
  }
}

function redraw() {
  renderSheets();
  const entry = selectedEntry();
  const queue = byId("queue");
  queue.replaceChildren();
  byId("journal-actions").hidden = !entry;
  if (!entry) {
    byId("summary").textContent = "导入一张填涂表开始复核。";
    byId("evidence").hidden = true;
    return;
  }
  const { report } = entry;
  byId("summary").textContent = `${activeId} · ${report.answers.length} 题 · ${report.pending.length} 题待复核`;
  const indices = byId("show-all").checked
    ? report.answers.map((answer) => answer.question) : report.pending;
  if (!indices.includes(activeQuestion)) activeQuestion = indices[0] ?? null;
  for (const index of indices) {
    const reading = report.scan.readings[index];
    const finding = report.answers[index].manual ? "人工确认" : labels[reading.finding];
    queue.append(button(`第 ${index + 1} 题 · ${finding}`, () => {
      activeQuestion = index;
      redraw();
    }, activeQuestion === index));
  }
  renderEvidence(entry, activeQuestion);
}

function decide(action) {
  const entry = selectedEntry();
  if (!entry || activeQuestion === null) return;
  const options = action === "choose"
    ? [...byId("options-grid").querySelectorAll("input:checked")].map((item) => Number(item.value)) : [];
  const payload = JSON.stringify({ action, options });
  entry.report = result(engine.sheet_review(
    entry.handle, activeQuestion, payload, value("note"),
    entry.report.journal.events.length,
  ));
  redraw();
  say("复核决定已记录。");
}

byId("template-form").addEventListener("submit", safe((event) => {
  event.preventDefault();
  templateFromForm();
  say("模板已更新。");
}));
byId("print").addEventListener("click", safe(() => {
  const serial = value("serial");
  if (serial && !byId("serial").reportValidity()) return;
  const svg = serial ? engine.numbered_svg(config, Number(serial)) : engine.template_svg(config);
  download(serial ? `marksheet-${serial}.svg` : "marksheet.svg", result(svg), "image/svg+xml");
}));
byId("demo").addEventListener("click", safe(() => {
  let bytes;
  let handle;
  const id = idFromName("模拟样张");
  result(engine.make_demo(config, (value) => { bytes = value; }));
  result(engine.open_pgm(bytes, config, id, (value) => { handle = value; }));
  store(id, handle);
  say("已载入模拟样张。");
}));
byId("images").addEventListener("change", safe(async (event) => {
  if (importing) return;
  importing = true;
  event.target.disabled = true;
  const template = config;
  const files = [...event.target.files];
  let accepted = 0;
  const failures = [];
  try {
    for (const file of files) {
      if (sheets.size >= MAX_PAGES) {
        failures.push(`批次已达到 ${MAX_PAGES} 张上限。`);
        break;
      }
      try {
        const recovered = await readImage(file, template);
        if (!recovered) {
          failures.push(`${file.name}：已跳过手动定位。`);
          continue;
        }
        const { id, handle } = recovered;
        if (config !== template) throw new Error("识别期间模板发生变化。");
        store(id, handle);
        accepted += 1;
      } catch (error) {
        failures.push(`${file.name}：${error.message}`);
      }
    }
    say([`已导入 ${accepted} 张。`, ...failures].join(" "), Boolean(failures.length));
  } finally {
    event.target.value = "";
    event.target.disabled = false;
    importing = false;
  }
}));
byId("show-all").addEventListener("change", safe(redraw));
byId("confirm").addEventListener("click", safe(() => decide("choose")));
byId("blank").addEventListener("click", safe(() => decide("blank")));
byId("reject").addEventListener("click", safe(() => decide("reject")));
byId("reset").addEventListener("click", safe(() => {
  const entry = selectedEntry();
  if (!entry || activeQuestion === null) return;
  entry.report = result(engine.sheet_reset(entry.handle, activeQuestion, entry.report.journal.events.length));
  redraw();
}));
byId("save-review").addEventListener("click", safe(() => {
  const entry = selectedEntry();
  if (entry) download(`${activeId}-review.json`, JSON.stringify(entry.report.journal, null, 2), "application/json");
}));
byId("load-review").addEventListener("change", safe(async (event) => {
  const entry = selectedEntry();
  const file = event.target.files[0];
  event.target.value = "";
  if (!entry || !file) return;
  if (file.size > 8_000_000) throw new Error("复核记录文件过大。");
  if (entry.report.journal.events.length && !window.confirm("用导入的记录替换当前未保存的决定吗？")) return;
  let handle;
  const data = await file.text();
  if (selectedEntry() !== entry) throw new Error("读取期间已切换表单。");
  const journal = JSON.parse(data);
  if (journal.sheet_id !== activeId) throw new Error("复核记录的表单名称与当前表单不同。");
  entry.report = result(engine.sheet_restore(entry.handle, data, (restored) => { handle = restored; }));
  entry.handle = handle;
  redraw();
  say("复核记录已恢复。");
}));
byId("export-batch").addEventListener("click", safe(() => {
  const parts = [];
  for (const id of [...sheets.keys()].sort()) {
    const csv = result(engine.sheet_csv(sheets.get(id).handle, false));
    parts.push(parts.length ? csv.slice(csv.indexOf("\r\n") + 2) : csv);
  }
  download("marksheet-batch.csv", "\uFEFF" + parts.join(""), "text/csv;charset=utf-8");
}));
// One local snapshot is stored atomically. Each PGM contains the exact
// grayscale pixels used for recognition, including manually positioned pages.
async function batchArchive(snapshot) {
  const db = await new Promise((resolve, reject) => {
    const request = indexedDB.open("moon-marksheet", 1);
    request.onupgradeneeded = () => request.result.createObjectStore("snapshots");
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  try {
    return await new Promise((resolve, reject) => {
      const transaction = db.transaction("snapshots", snapshot ? "readwrite" : "readonly");
      const records = transaction.objectStore("snapshots");
      const request = snapshot ? records.put(snapshot, "current") : records.get("current");
      transaction.oncomplete = () => resolve(request.result);
      transaction.onabort = () => reject(transaction.error);
    });
  } finally {
    db.close();
  }
}

byId("save-batch").addEventListener("click", safe(async () => {
  if (importing || !sheets.size) return;
  if (!window.confirm("用当前批次替换本机存档？")) return;
  const pages = [...sheets.values()].map(({ handle, report }) => ({
    image: new Blob([engine.sheet_pgm(handle)]),
    journal: report.journal,
  }));
  await batchArchive({ version: 1, template: config, pages });
  say(`已保存 ${pages.length} 张表单和复核记录。`);
}));

byId("restore-batch").addEventListener("click", safe(async () => {
  if (importing) return;
  if (sheets.size) throw new Error("请先保存并移除当前批次，再恢复本机存档。");
  importing = true;
  try {
    const stored = await batchArchive();
    if (!stored) throw new Error("本机还没有批次存档。");
    if (stored.version !== 1 || !Array.isArray(stored.pages) ||
        !stored.pages.length || stored.pages.length > MAX_PAGES) {
      throw new Error("批次存档格式无效。");
    }
    const pages = new Map();
    const seen = new Set();
    for (const { image, journal } of stored.pages) {
      let handle;
      const bytes = new Uint8Array(await image.arrayBuffer());
      result(engine.restore_pgm(bytes, stored.template, JSON.stringify(journal),
        (opened) => { handle = opened; }));
      const entry = batchEntry(handle, pages, seen);
      if (pages.has(journal.sheet_id)) throw new Error("存档中有重复的表单名称。");
      seen.add(entry.fingerprint);
      pages.set(journal.sheet_id, entry);
    }
    if (sheets.size) throw new Error("恢复期间当前批次发生变化。");
    const template = JSON.parse(stored.template);
    config = stored.template;
    byId("title").value = template.title;
    byId("questions").value = template.questions.length;
    byId("options").value = template.questions[0].options;
    byId("max-marks").value = template.questions[0].max_marks;
    byId("active-template").textContent = `${template.title} · ${template.questions.length} 题`;
    for (const [id, entry] of pages) {
      sheets.set(id, entry);
      fingerprints.add(entry.fingerprint);
    }
    activeId = sheets.keys().next().value;
    activeQuestion = null;
    redraw();
    say(`已恢复 ${sheets.size} 张表单和复核记录。`);
  } finally {
    importing = false;
  }
}));

byId("grade-key").addEventListener("change", safe(async (event) => {
  const file = event.target.files[0];
  event.target.value = "";
  if (!file) return;
  if (file.size > 1_000_000) throw new Error("答案键文件过大。");
  const key = await file.text();
  const grades = [...sheets.keys()].sort().map((id) => result(engine.sheet_grade(sheets.get(id).handle, key)));
  if (!grades.length) throw new Error("请先导入表单。");
  const questions = grades[0].items.map(({ question }) => ({
    question, correct: 0, incorrect: 0, unanswered: 0, invalid: 0,
  }));
  for (const grade of grades) {
    for (const item of grade.items) questions[item.question][item.status] += 1;
  }
  download("marksheet-grades.json", JSON.stringify({ grades, questions }, null, 2), "application/json");
  say(`已生成 ${grades.length} 张表单的成绩和逐题统计。`);
}));

templateFromForm();
redraw();
