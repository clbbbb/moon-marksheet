"""Exercise the complete CLI pipeline on deterministic synthetic forms."""
import argparse
import csv
import io
import json
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "_build/js/debug/build/cmd/main/main.js"
TEMPLATE = ROOT / "examples/template.json"
INK = ROOT / "examples/ink.json"
TRUTH = ROOT / "examples/truth.json"
KEY = ROOT / "examples/key.json"


def call(*args, expected=0):
    process = subprocess.run(["node", str(CLI), *map(str, args)], capture_output=True)
    assert process.returncode == expected, (args, process.returncode, process.stderr.decode())
    return process.stdout


def encode(path, value):
    path.write_text(json.dumps(value), encoding="utf-8")
    return path


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("output", type=Path)
    folder = args.parse_args().output.resolve()
    folder.mkdir(parents=True)
    (folder / "form.svg").write_bytes(call("print", TEMPLATE))
    entries, metrics = [], {}
    for mode in ("normal", "skew", "shadow"):
        image = folder / f"{mode}.pgm"
        image.write_bytes(call("fixture", TEMPLATE, INK, mode))
        scan = json.loads(call("scan", TEMPLATE, image, mode))
        assert scan["pending"] == [1, 4], (mode, scan["pending"])
        assert scan["answers"][0]["outcome"]["selected"] == [1]
        assert scan["answers"][2]["outcome"]["status"] == "blank"
        assert scan["answers"][3]["outcome"]["selected"] == [1, 4]
        assert scan["answers"][4]["outcome"]["status"] == "pending"
        assert scan["answers"][5]["outcome"]["selected"] == [3]
        (folder / f"{mode}-scan.json").write_bytes(call("scan", TEMPLATE, image, mode))
        entries.append({"id": mode, "image": image.name, "journal": f"{mode}-review.json"})
        journal = folder / f"{mode}-review.json"
        journal.write_bytes(call("start", TEMPLATE, image, mode))
        manifest = encode(folder / "batch.json", {"version": 1, "sheets": entries})
        call("export", TEMPLATE, manifest, expected=3)
        pending_csv = call("export", TEMPLATE, manifest, "--allow-pending")
        assert b",pending," in pending_csv
        select_a = encode(folder / "select-a.json", {"action": "choose", "options": [0]})
        stage = folder / "stage.json"
        stage.write_bytes(call("review", TEMPLATE, image, journal, 0, 2, select_a, "Light A confirmed"))
        call("review", TEMPLATE, image, stage, 0, 2, select_a, "Stale revision", expected=3)
        crop = call("crop", TEMPLATE, image, 2, 1)
        assert crop.startswith(b"P5")
        (folder / f"{mode}-evidence.pgm").write_bytes(crop)
        select_c = encode(folder / "select-c.json", {"action": "choose", "options": [2]})
        journal.write_bytes(call("review", TEMPLATE, image, stage, 1, 5, select_c, "C confirmed after erase"))
        metrics[mode] = json.loads(call("evaluate", TEMPLATE, image, journal, TRUTH))
        assert metrics[mode]["auto_errors"] == 0
        assert metrics[mode]["reviewed_correct"] == 2
        assert metrics[mode]["unresolved"] == 0
    summary = json.loads(call("stats", TEMPLATE, manifest))
    assert summary == {"sheets": 3, "answered": 15, "blank": 3, "invalid": 0, "pending": 0, "manually_reviewed": 6}
    audit = json.loads(call("audit", TEMPLATE, manifest, "json"))
    assert audit["summary"] == summary
    assert audit["questions"][1]["machine"]["ambiguous"] == 3
    assert audit["questions"][1]["option_counts"] == [3, 0, 0, 0]
    assert audit["questions"][4]["machine"]["too_many"] == 3
    assert audit["questions"][4]["final"]["answered"] == 3
    rows = list(csv.DictReader(io.StringIO(call("audit", TEMPLATE, manifest, "csv").decode())))
    assert rows[1]["A"] == "3" and rows[4]["C"] == "3" and rows[4]["H"] == ""
    encode(folder / "question-audit.json", audit)
    result = call("export", TEMPLATE, manifest)
    assert len(list(csv.DictReader(io.StringIO(result.decode())))) == 18
    (folder / "answers.csv").write_bytes(result)
    grades = list(csv.DictReader(io.StringIO(call("grade", TEMPLATE, manifest, KEY, "csv").decode())))
    assert len(grades) == 3 and all(row["points"] == "6" for row in grades)
    encode(folder / "metrics.json", metrics)
    truth = encode(folder / "truth.json", json.loads(TRUTH.read_text()))
    calibration = encode(folder / "calibration.json", {
        "version": 1,
        "cases": [{"image": entry["image"], "truth": truth.name} for entry in entries],
    })
    policies = encode(folder / "policies.json", [
        {"possible": 0.13, "filled": 0.40, "minimum_paper": 90, "minimum_ring": 0.10},
        {"possible": 0.25, "filled": 0.50, "minimum_paper": 90, "minimum_ring": 0.10},
    ])
    tradeoffs = json.loads(call("calibrate", TEMPLATE, calibration, policies))
    assert tradeoffs[0]["automatic_errors"] == 0 and tradeoffs[0]["deferred"] == 6
    assert tradeoffs[1]["missed_marks"] == 3 and tradeoffs[1]["deferred"] == 3
    assert all(point["registration_failures"] == 0 for point in tradeoffs)
    rejected = folder / "registration-failure.pgm"
    rejected.write_bytes(b"P5\n240 240\n255\n" + bytes([255]) * (240 * 240))
    failed_case = {"image": rejected.name, "truth": truth.name}
    mixed_manifest = encode(folder / "calibration-mixed.json", {
        "version": 1,
        "cases": [{"image": entries[0]["image"], "truth": truth.name}, failed_case],
    })
    mixed = json.loads(call("calibrate", TEMPLATE, mixed_manifest, policies))
    assert all(point["total"] == 6 and point["registration_failures"] == 1 for point in mixed)
    rejected_manifest = encode(folder / "calibration-rejected.json", {
        "version": 1, "cases": [failed_case],
    })
    all_rejected = json.loads(call("calibrate", TEMPLATE, rejected_manifest, policies))
    assert all(point["total"] == 0 and point["registration_failure_rate"] == 1
               and point["automatic_error_rate"] is None for point in all_rejected)
    encode(folder / "calibration-results.json", tradeoffs)
    print(json.dumps({"metrics": metrics, "summary": summary}, indent=2))


if __name__ == "__main__":
    main()
