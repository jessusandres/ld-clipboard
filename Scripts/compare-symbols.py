#!/usr/bin/env python3
"""Compare original/stripped Release binaries using isolated diagnostic smoke runs."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import time


def command(args):
    return subprocess.run(args, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=Path(".swift-build/release/LDClipboard"))
    parser.add_argument("--size-binary", type=Path)
    parser.add_argument("--output", type=Path, default=Path(".swift-build/symbol-comparison"))
    parser.add_argument("--runs", type=int, default=30)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    original = args.output / "original"
    stripped = args.output / "stripped"
    shutil.copy2(args.binary, original)
    shutil.copy2(args.binary, stripped)
    command(["xcrun", "strip", "-x", str(stripped)])
    variants = [("original", original), ("stripped", stripped)]
    if args.size_binary:
        sized = args.output / "size-stripped"
        shutil.copy2(args.size_binary, sized)
        command(["xcrun", "strip", "-x", str(sized)])
        variants.append(("size_stripped", sized))
    for _, binary in variants:
        command(["codesign", "--force", "--sign", "-", str(binary)])
        command(["codesign", "--verify", "--strict", str(binary)])
    report = {"runs": [], "sizes": {name: binary.stat().st_size for name, binary in variants},
              "uuids": {name: command(["xcrun", "dwarfdump", "--uuid", str(binary)]).stdout.decode().strip() for name, binary in variants}}
    env = {key: os.environ[key] for key in ("HOME", "TMPDIR", "USER", "LOGNAME") if key in os.environ}
    env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    # Alternate order to reduce drift; no flushing OS caches or claim of cold launches.
    for iteration in range(args.runs):
        ordered = variants[iteration % len(variants):] + variants[:iteration % len(variants)]
        for name, binary in ordered:
            start = time.monotonic()
            result = subprocess.run([str(binary.resolve()), "--diagnostic-smoke"], env=env, capture_output=True, check=True)
            data = json.loads(result.stdout)
            data.update(variant=name, run=iteration + 1, launch_to_exit_ms=(time.monotonic() - start) * 1000)
            report["runs"].append(data)
    (args.output / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    for variant, _ in variants:
        rows = [row for row in report["runs"] if row["variant"] == variant]
        values = sorted(row["launch_to_exit_ms"] for row in rows)
        print(json.dumps({"variant": variant, "bytes": report["sizes"][variant], "runs": len(rows),
                          "p50_launch_exit_ms": values[(len(values) - 1) // 2], "p95_launch_exit_ms": values[int(.95 * len(values) + .999) - 1]}))


if __name__ == "__main__":
    main()
