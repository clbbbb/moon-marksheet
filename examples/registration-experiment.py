"""Compare automatic and manual registration on identical synthetic inputs."""

import argparse
import json
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "_build/js/debug/build/cmd/main/main.js"
TEMPLATE = ROOT / "examples/template.json"
MARKS = ROOT / "examples/ink.json"
CORNERS = [(51, 51), (788, 51), (788, 1136), (51, 1136)]


def run(cli, *args):
    return subprocess.run(["node", str(cli), *map(str, args)], capture_output=True)


def write_pgm(path, width, height, pixels):
    path.write_bytes(f"P5\n{width} {height}\n255\n".encode() + pixels)
    return path


def probe(cli, image, corners=None):
    call = ["scan", TEMPLATE, image, "experiment"]
    if corners is not None:
        call = ["scan-corners", TEMPLATE, image, "experiment", corners]
    result = run(cli, *call)
    if result.returncode:
        return {"failure": result.stderr.decode("utf-8").strip()}
    report = json.loads(result.stdout)
    readings = report["scan"]["readings"]
    truth = json.loads((ROOT / "examples/truth.json").read_text(encoding="utf-8"))
    pending = set(report["pending"])
    return {
        "automatic_errors": sum(
            item["selected"] != expected
            for index, (item, expected) in enumerate(zip(readings, truth, strict=True))
            if index not in pending
        ),
        "missed_mark_questions": sum(
            bool(set(expected) - set(item["selected"]))
            for index, (item, expected) in enumerate(zip(readings, truth, strict=True))
            if index not in pending
        ),
        "review_questions": len(pending),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, help="JS CLI built from commit a001016")
    args = parser.parse_args()
    with TemporaryDirectory(prefix="marksheet-registration-") as temp:
        folder = Path(temp)
        corners = folder / "corners.json"
        corners.write_text(json.dumps([{"x": x, "y": y} for x, y in CORNERS]), encoding="utf-8")
        cases = {}
        for mode in ("normal", "skew", "shadow"):
            result = run(CLI, "fixture", TEMPLATE, MARKS, mode)
            result.check_returncode()
            cases[mode] = folder / f"{mode}.pgm"
            cases[mode].write_bytes(result.stdout)
        normal = cases["normal"].read_bytes()
        header = re.match(rb"P5\s+(\d+)\s+(\d+)\s+255\n", normal)
        width, height = map(int, header.groups())
        pixels = normal[header.end():]
        assert len(pixels) == width * height
        damaged = bytearray(pixels)
        for row in range(33, 69):
            start = row * width + 33
            damaged[start:start + 36] = bytes([255]) * 36
        cases["one_missing_marker"] = write_pgm(folder / "missing.pgm", width, height, damaged)
        dual = bytearray()
        for y in range(height):
            row = pixels[y * width:(y + 1) * width]
            dual.extend(row + bytes([255]) * 20 + row)
        cases["two_matching_pages"] = write_pgm(folder / "dual.pgm", 2 * width + 20, height, dual)
        # Deterministic camera-like darkening with bounded sensor noise.
        import random
        rng = random.Random(20261226)
        noisy = bytearray(max(0, min(255, int(p * (0.75 + 0.22 * (i % width) / width))
                                    + rng.randint(-6, 6))) for i, p in enumerate(pixels))
        cases["uneven_exposure"] = write_pgm(folder / "exposure.pgm", width, height, noisy)

        results = {}
        for name, image in cases.items():
            entry = {"current_auto": probe(CLI, image)}
            if name in ("one_missing_marker", "two_matching_pages"):
                entry["current_manual"] = probe(CLI, image, corners)
                assert "failure" in entry["current_auto"]
                assert entry["current_manual"]["automatic_errors"] == 0
            else:
                assert entry["current_auto"]["automatic_errors"] == 0
            if args.baseline:
                entry["baseline_auto"] = probe(args.baseline.resolve(), image)
            results[name] = entry
        print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
