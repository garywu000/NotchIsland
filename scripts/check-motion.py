#!/usr/bin/env python3
"""Measure the QA-enabled app on the local Mac with xctrace and SpikeLab."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile
import uuid
import xml.etree.ElementTree as ET


def export(folder, name, selector):
    path = folder / (name + ".xml")
    subprocess.run(["xcrun", "xctrace", "export", "--input", str(folder / "animation.trace"),
                    "--xpath", "/trace-toc/run/data/table" + selector, "--output", str(path)], check=True)
    root = ET.parse(path)
    objects = {el.get("id"): el for el in root.iter() if "id" in el.attrib}
    rows = root.findall("./node/row")
    return [[objects[col.get("ref")] if "ref" in col.attrib else col for col in row] for row in rows]


def measure(folder):
    marks = export(folder, "marks", '[@schema="os-signpost"][@category="PointsOfInterest"]')
    events = {r[3].text: r for r in marks if r[6].text == "Island animation check"}
    if events.keys() != {"Begin", "End"}:
        raise ValueError("The trace does not contain a complete benchmark interval")
    start, end = events["Begin"], events["End"]
    if start[5].text != end[5].text or start[2].get("fmt") != end[2].get("fmt"):
        raise ValueError("The benchmark begin and end markers do not match")
    pid = start[2].get("fmt")
    cycle_count = re.fullmatch(r"cycles=(\d+)", end[11].get("fmt", ""))
    if cycle_count is None:
        raise ValueError("The benchmark did not report a cycle count")
    cycles = int(cycle_count[1])
    lo, hi = int(start[0].text), int(end[0].text)
    frames = export(folder, "frames", '[@schema="hitches-frame-lifetimes"]')
    swaps = {(r[2].text, r[3].text) for r in frames if lo <= int(r[0].text) < hi}
    if not swaps:
        raise ValueError("No measured display frames inside the benchmark")
    hitches = export(folder, "hitches", '[@schema="hitches"]')
    durations = {(r[6].text, r[4].text): int(r[1].text) for r in hitches
                 if lo <= int(r[0].text) < hi and r[2].get("fmt") == pid and r[3].text == "0"}
    return dict(cycles=cycles, display_swaps=len(swaps), app_hitches=len(durations),
                hitches_at_least_16ms=sum(duration >= 16_000_000 for duration in durations.values()),
                hitch_ms=round(sum(durations.values()) / 1e6, 2),
                worst_ms=round(max(durations.values(), default=0) / 1e6, 2),
                seconds=round((hi-lo)/1e9, 3))


def record(folder, spike, cycles):
    notification = "dev.notchisland.qa." + uuid.uuid4().hex
    recording_seconds = int(1.15 * cycles) + 4
    waiter = subprocess.Popen(["notifyutil", "-1", notification], stdout=subprocess.DEVNULL)
    try:
        with (folder / "record.log").open("w") as log:
            trace = subprocess.Popen(["xcrun", "xctrace", "record", "--template", "Blank", "--instrument",
                                      "Hitches", "--instrument", "Points of Interest", "--attach", "NotchIsland",
                                      "--notify-tracing-started", notification, "--no-prompt", "--output",
                                      str(folder / "animation.trace"), "--time-limit", f"{recording_seconds}s"],
                                     stdout=log, stderr=subprocess.STDOUT)
            try:
                waiter.wait(timeout=45)
                subprocess.run([spike, "island", f"animation-check:{cycles}"], check=True)
                if trace.wait(timeout=recording_seconds + 180) != 0:
                    raise RuntimeError(f"Recording failed, see {log.name}")
            finally:
                if trace.poll() is None:
                    trace.terminate()
                    trace.wait()
    finally:
        if waiter.poll() is None:
            waiter.terminate()
            waiter.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--spike", help="path to built SpikeLab")
    parser.add_argument("--analyze", type=Path, help="an existing directory containing animation.trace")
    parser.add_argument("--cycles", type=int, choices=range(1, 51), default=50, metavar="1..50")
    args = parser.parse_args()
    folder = args.analyze or Path(tempfile.mkdtemp(prefix="notch-motion-"))
    if not args.analyze:
        if not args.spike:
            parser.error("recording requires --spike")
        print(folder, flush=True)
        record(folder, args.spike, args.cycles)
    result = measure(folder)
    print(json.dumps(result), flush=True)
    if result["cycles"] != args.cycles:
        raise SystemExit("Incomplete run; exclude it from the count.")
