# MoonMarkSheet

离线纸质填涂识别和复核工具。打印本项目的 A4 模板，用手机拍照或扫描，再在本机识别。浅涂、疑似多选和图像不清的题进入人工队列，复核时显示每个选项的原图裁剪。

## Mooncakes

```sh
moon add clbbbb/marksheet
```

## 浏览器上手

复现时建议使用 moonc 1.0.0-rc3（可用 `moon version --all` 核对），以及 Node.js 22 或更新版本。

```sh
moon build --target js --deny-warn
node web/serve.mjs
```

打开 [127.0.0.1:4173](http://127.0.0.1:4173)。也可以把端口作为 `serve.mjs` 的第一个参数传入。

1. 先点「载入模拟样张」试用，或设置题数、选项数和每题最多选择数。
2. 下载模板并按 A4 实际尺寸打印。可选印刷编号用于区分不同纸张，同一编号的不同照片在一个批次中会被拒绝。
3. 保持整页和四个定位方块在画面内，页面尽量占满照片。导入 JPEG、PNG、WebP 或 PGM，建议一张图一张表。
4. 逐题查看原图裁剪，确认选项、记为空白或标为无效。所有待复核题处理后才可导出批次 CSV。

网页由本机回环地址提供，图片和计算留在浏览器。自动定位失败时，可以在原图上按模板的左上、右上、右下、左下顺序标记四角，识别仍需通过印刷模板码校验。

「保存批次到本机」会将本批照片的灰度图和复核记录存入当前浏览器的 IndexedDB。同一浏览器打开同一个地址和端口，在空批次中点击「恢复本机批次」即可继续。可保存一个批次，保存会替换该存档。复核结束后可导入与 CLI 相同格式的答案键 JSON，下载包含成绩和逐题统计的 JSON。

关闭页面前可下载每张表的复核记录。恢复时用相同模板和原文件重新导入，再载入复核记录。浏览器一批最多保留 40 张。

## CLI 与批次

库包可直接用于 MoonBit 应用。CLI 使用 Node.js 的文件系统接口，读取 P2/P5 灰度 PGM。

```sh
node _build/js/debug/build/cmd/main/main.js --help
node _build/js/debug/build/cmd/main/main.js print examples/template.json > form.svg
python -B examples/demo.py demo-output
```

演示会生成三张模拟表，逐张识别、裁切证据、复核、评分和导出。用 Python 的演示脚本可避免旧版 Windows PowerShell 重定向产生 UTF-16 文本或损坏二进制 PGM。

CLI 常用子命令：

| 命令 | 用途 |
| --- | --- |
| `template TITLE QUESTIONS OPTIONS MAX_MARKS` | 生成均匀题型的模板 JSON |
| `print-numbered TEMPLATE SERIAL` | 生成带印刷编号的 A4 SVG |
| `scan TEMPLATE IMAGE ID` | 输出各题判定、裁剪坐标和待复核列表 |
| `scan-corners TEMPLATE IMAGE ID CORNERS` | 手工给出模板顺序的四个方块中心，仍校验印刷模板码 |
| `start TEMPLATE IMAGE ID` | 输出空复核记录 |
| `review TEMPLATE IMAGE JOURNAL REVISION QUESTION ACTION NOTE` | 应用一条人工决定，输出新记录 |
| `inspect TEMPLATE IMAGE JOURNAL` | 重放已保存的记录并输出最终状态 |
| `export TEMPLATE MANIFEST` | 导出整批 CSV，有待复核时返回退出码 3 |
| `audit TEMPLATE MANIFEST csv\|json` | 查看每题机器判定与最终结果分布 |
| `grade TEMPLATE MANIFEST KEY csv\|json` | 使用答案键评分，多选要求选项集合完全一致 |
| `calibrate TEMPLATE MANIFEST POLICIES` | 用已标注的样张比较判定阈值 |

复核命令参数中的题号和选项从 1 开始，JSON 使用从 0 开始的索引。决定文件形如 `{"action":"choose","options":[1]}`，也支持 `blank` 和 `reject`，后二者的 `options` 为空数组。修订号从 0 开始。一个批次清单形如 `{"version":1,"sheets":[{"id":"A01","image":"a01.pgm","journal":"a01-review.json"}]}`，图片和日志路径相对于清单所在目录。导出照片相关数据前，人工抽查自动接受的行。

## 验证与边界

```sh
moon test --deny-warn
moon test --target js --deny-warn
moon build --target js --deny-warn
node examples/browser-api.mjs
python -B examples/demo.py demo-output
```

识别先按图像象限搜索四角，失败时再从全图筛选角标组合。单应变换对齐页面后，逐格按局部对比度核对模板码。填涂评分采用多点白底估计，内缘墨迹达到阈值时会将原本判空的选项送审。印刷编号带 CRC-8，用于检测读码误差。复核记录保存原图指纹、识别配置和人工变更，可以重放，适合本地复核数据交换。复核记录也保存识别算法版本，旧记录按旧算法恢复。

演示使用已知答案的合成图片。正视、偏斜和阴影三张表各有 6 题，默认配置共自动接受 12 题，合成数据中未观察到错误，共 6 题进入人工队列。较高的浅涂候选阈值只送审 3 题，但漏掉另外 3 处浅涂。校准报告单独统计整页定位或读码失败，自动错误率和送审率按成功读取的题目计算。真实打印机、笔迹、曝光和遮挡需要单独测试。当前支持本项目的带定位标记模板。模板边缘缺失、定位码不一致或无法读取的图片会报告错误。当前算法识别填涂，不读取手写文字。

定位对照实验可运行 `python -B examples/registration-experiment.py`。要对照旧版，另行构建提交 `a001016`，用 `--baseline` 传入该版本的 JS CLI 文件。正视、透视偏斜、阴影样张各 6 题，两版合计均为自动判定 12 题、送审 6 题、自动误判 0 题。缺一个角标时，两版自动定位均失败，新版手动恢复成功。两张相同模板同时入镜时，旧版会自动选定一张，新版会要求手动选角。这些结果来自合成样张。

使用 Chromium 或 Microsoft Edge 验证实际页面时，设置 `MARKSHEET_BROWSER` 为浏览器可执行文件路径，再运行 `node examples/browser-page.mjs`。它会试跑浏览器 PNG 导入、人工复核和 CSV 下载。
