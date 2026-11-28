#!/usr/bin/env python3
"""Profile isolated XCTest scenarios using macOS per-process rusage counters.

Build first with `swift test --scratch-path .swift-build -c release`.
No general pasteboard payloads or production history are read.
"""
import argparse
import ctypes
import json
import os
from pathlib import Path
import platform
import selectors
import signal
import subprocess
import time


# Layout from the installed SDK's sys/resource.h, rusage_info_v4.
NAMES = """user_time system_time pkg_idle_wkups interrupt_wkups pageins wired_size resident_size
phys_footprint proc_start_abstime proc_exit_abstime child_user_time child_system_time
child_pkg_idle_wkups child_interrupt_wkups child_pageins child_elapsed_abstime diskio_bytesread
diskio_byteswritten cpu_time_qos_default cpu_time_qos_maintenance cpu_time_qos_background
cpu_time_qos_utility cpu_time_qos_legacy cpu_time_qos_user_initiated cpu_time_qos_user_interactive
billed_system_time serviced_system_time logical_writes lifetime_max_phys_footprint instructions
cycles billed_energy serviced_energy interval_max_phys_footprint runnable_time""".split()


class Usage(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in NAMES]


class Timebase(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


TIMEBASE = Timebase()
ctypes.CDLL("/usr/lib/libSystem.B.dylib").mach_timebase_info(ctypes.byref(TIMEBASE))
TICK_NANOSECONDS = TIMEBASE.numer / TIMEBASE.denom


LIBPROC = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
LIBPROC.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_void_p]
LIBPROC.proc_pid_rusage.restype = ctypes.c_int


def usage(pid):
    result = Usage()
    if LIBPROC.proc_pid_rusage(pid, 4, ctypes.byref(result)) != 0:
        return None
    return {name: getattr(result, name) for name in NAMES}


def measure(test_bundle, method, variables, output, interval):
    # xctest can print its environment on launch failure: explicitly exclude unrelated credentials.
    env = {key: os.environ[key] for key in ("HOME", "TMPDIR", "USER", "LOGNAME", "DEVELOPER_DIR") if key in os.environ}
    env.update(PATH="/usr/bin:/bin:/usr/sbin:/sbin", LD_RUN_RUNTIME_BENCHMARKS="1", **variables)
    command = ["/usr/bin/xcrun", "xctest", "-XCTest", f"LDClipboardTests.RuntimePerformanceTests/{method}", str(test_bundle.resolve())]
    events, stages, active = [], [], None
    peak, last_usage, buffer = 0, None, b""
    start = time.monotonic()
    with output.open("wb") as log:
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, start_new_session=True)
        selector = selectors.DefaultSelector()
        selector.register(process.stdout, selectors.EVENT_READ)
        try:
            while selector.get_map():
                current = usage(process.pid)
                if current:
                    last_usage = current
                    peak = max(peak, current["phys_footprint"])
                    if active:
                        active["peak_sampled_footprint_bytes"] = max(active["peak_sampled_footprint_bytes"], current["phys_footprint"])
                        active["samples"] += 1
                for key, _ in selector.select(interval):
                    chunk = os.read(key.fileobj.fileno(), 65536)
                    if not chunk:
                        selector.unregister(key.fileobj)
                        continue
                    log.write(chunk)
                    log.flush()
                    buffer += chunk
                    while b"\n" in buffer:
                        line, buffer = buffer.split(b"\n", 1)
                        if not line.startswith(b"RUNTIME_EVENT "):
                            continue
                        event = json.loads(line[len(b"RUNTIME_EVENT "):])
                        snapshot = usage(process.pid) or last_usage
                        event["usage"] = snapshot
                        events.append(event)
                        if event["event"] == "begin":
                            active = {"stage": event["stage"], "baseline": snapshot, "start": time.monotonic(),
                                      "peak_sampled_footprint_bytes": snapshot["phys_footprint"], "samples": 0}
                        elif event["event"] == "end" and active:
                            before = active.pop("baseline")
                            active["wall_seconds"] = time.monotonic() - active.pop("start")
                            active["baseline_footprint_bytes"] = before["phys_footprint"]
                            active["end_footprint_bytes"] = snapshot["phys_footprint"]
                            active["peak_sampled_footprint_bytes"] = max(active["peak_sampled_footprint_bytes"], snapshot["phys_footprint"])
                            active["cpu_seconds"] = (snapshot["user_time"] + snapshot["system_time"] - before["user_time"] - before["system_time"]) * TICK_NANOSECONDS / 1e9
                            for name in ("interrupt_wkups", "pkg_idle_wkups", "diskio_bytesread", "diskio_byteswritten"):
                                active[name] = snapshot[name] - before[name]
                            active["result"] = {k: v for k, v in event.items() if k != "usage"}
                            stages.append(active)
                            active = None
            code = process.wait()
        except BaseException:
            os.killpg(process.pid, signal.SIGTERM)
            process.wait()
            raise
        finally:
            selector.close()
    if code or not stages:
        raise RuntimeError(f"Scenario failed (exit {code}); inspect {output}")
    return {"method": method, "variables": variables, "wall_seconds": time.monotonic() - start,
            "peak_sampled_process_footprint_bytes": peak, "final_usage": last_usage,
            "stages": stages, "events": events, "log": str(output)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenario", choices=["idle", "capture", "capture-repeat", "images", "search-ui", "windows", "stress", "all"])
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--idle-seconds", type=float, default=600)
    parser.add_argument("--tolerance", type=float, default=0)
    parser.add_argument("--output", type=Path, default=Path(".swift-build/runtime-profile"))
    parser.add_argument("--fixture-producer", type=Path, default=Path(".swift-build/fixture-producer"))
    parser.add_argument("--test-bundle", type=Path, default=Path(".swift-build/release/LDClipboardTests.xctest"))
    args = parser.parse_args()
    if args.repeats < 1 or args.idle_seconds <= 0 or not args.test_bundle.is_dir():
        parser.error("Use positive repeats/duration and an existing compiled test bundle")
    args.output.mkdir(parents=True, exist_ok=True)
    scenarios = {
        "idle": [("testRuntimeIdle", {"LD_IDLE_SECONDS": str(args.idle_seconds), "LD_TIMER_TOLERANCE": str(args.tolerance)})],
        "capture": [("testRuntimeCapture", {"LD_CAPTURE_ITEMS": str(n), "LD_FIXTURE_PRODUCER": str(args.fixture_producer.resolve())}) for n in (1, 10, 20)],
        "capture-repeat": [("testRuntimeCapture", {"LD_CAPTURE_ITEMS": "20", "LD_CAPTURE_EVENTS": "10", "LD_FIXTURE_PRODUCER": str(args.fixture_producer.resolve())})],
        "images": [("testRuntimeImages", {})],
        "search-ui": [("testRuntimeSearchWithUI", {"LD_SEARCH_ENTRIES": str(n)}) for n in (200, 2000)],
        "windows": [("testRuntimeWindowCycles", {})],
    }
    report = {"platform": platform.platform(), "architecture": platform.machine(), "sample_interval_seconds": 1 if args.scenario == "idle" else .02,
              "notes": "Per-process macOS rusage; sampled phase peaks can miss short spikes; lifetime peak includes fixture generation.", "runs": []}
    report["cpu_timebase"] = {"numer": TIMEBASE.numer, "denom": TIMEBASE.denom, "raw_unit": "mach_absolute_time"}
    selected = list(scenarios) if args.scenario == "all" else ([s for s in scenarios if s != "idle"] if args.scenario == "stress" else [args.scenario])
    for scenario in selected:
        for method, variables in scenarios[scenario]:
            for iteration in range(args.repeats):
                suffix = "-".join(value for key, value in variables.items() if key != "LD_FIXTURE_PRODUCER") or "default"
                log = args.output / f"{scenario}-{suffix}-{iteration + 1}.log"
                result = measure(args.test_bundle, method, variables, log, 1 if scenario == "idle" else .02)
                report["runs"].append(result)
                (args.output / "report.json").write_text(json.dumps(report, indent=2) + "\n")
                print(json.dumps({"scenario": scenario, "run": iteration + 1, "stages": result["stages"]}), flush=True)


if __name__ == "__main__":
    main()
