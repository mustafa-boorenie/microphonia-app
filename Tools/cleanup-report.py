"""Measure disagreement and latency on a local export. No text leaves the scratch directory."""
import argparse
import collections
import json
import math
from pathlib import Path
import sqlite3
import subprocess
import tempfile

from trial_metadata import MODELS, check_metadata


def index(path):
    rows = json.loads(path.read_text())
    by_id = {row["id"]: row for row in rows}
    if not rows or len(rows) != len(by_id):
        raise ValueError("Missing or duplicate cases")
    return by_id


def summarize(folder):
    keys = index(folder / "key.json")
    review = index(folder / "review.json")
    if keys.keys() != review.keys():
        raise ValueError("Case mismatch")
    counts = dict.fromkeys(["exactOutputMatches", "onlyWisprChanged", "onlyMicrophoniaChanged",
                            "bothChanged", "bothUnchanged", "fallbackClips", "basicClips"], 0)
    times = []
    engines = collections.Counter()
    states = collections.Counter()
    counts.update(clipsUsingModel=0, clipsAttemptingModel=0, modelOnlyClips=0,
                  modelOnlyChanged=0, mixedClips=0)
    for i, key in keys.items():
        row = review[i]
        side = key["candidate"]
        engine = key["engine"]
        elapsed = key["milliseconds"]
        check_metadata(key)
        state = key.get("availability") or "notChecked"
        if state not in {"notChecked", "unknown", "disabled", "available", "appleIntelligenceNotEnabled",
                         "deviceNotEligible", "modelNotReady", "missingDownload"}:
            raise ValueError("Invalid availability")
        states[state] += 1
        parts = set(engine.split(" + "))
        counts["clipsUsingModel"] += bool(parts & MODELS)
        counts["clipsAttemptingModel"] += bool(parts & (MODELS | {"Rules (guard)", "Rules (model error)"}))
        times.append(elapsed)
        engines[engine] += 1
        counts["fallbackClips"] += any(part.startswith("Rules (") for part in parts)
        counts["basicClips"] += engine.lower() == "rules"
        candidate = row[side]
        wispr = row["a" if side == "b" else "b"]
        raw = row["input"]
        counts["modelOnlyClips"] += parts <= MODELS
        counts["modelOnlyChanged"] += parts <= MODELS and candidate != raw
        counts["mixedClips"] += bool(parts & MODELS) and bool(parts - MODELS)
        counts["exactOutputMatches"] += candidate == wispr
        if candidate == raw:
            counts["bothUnchanged" if wispr == raw else "onlyWisprChanged"] += 1
        else:
            counts["onlyMicrophoniaChanged" if wispr == raw else "bothChanged"] += 1
    warm = sorted(times[1:])
    return dict(counts, cases=len(times), engines=engines, modelAvailability=states, firstMs=times[0],
                warmP50Ms=warm[(len(warm)-1)//2] if warm else None,
                warmP95Ms=warm[math.ceil(len(warm)*.95)-1] if warm else None,
                scope="Development text agreement only. No human accuracy or ASR measurement.")


def export_history(path, dest):
    with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True) as db:
        pairs = db.execute("""SELECT asrText, formattedText FROM History
            WHERE isArchived=0 AND trim(asrText)<>'' AND trim(formattedText)<>''
            ORDER BY timestamp DESC, transcriptEntityId""")
        dest.write_text(json.dumps([dict(raw=a, cleaned=b) for a, b in pairs]))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("export", nargs="?", type=Path)
    engine = parser.add_mutually_exclusive_group()
    engine.add_argument("--rules", dest="mode", action="store_const", const="rules")
    engine.add_argument("--openwhispr", dest="mode", action="store_const", const="openwhispr",
                        help="Use the embedded model installed by microphonia")
    engine.add_argument("--automatic", dest="mode", action="store_const", const="automatic",
                        help="Use Basic for finished short messages and OpenWhispr otherwise")
    parser.set_defaults(mode="apple")
    parser.add_argument("--check", action="store_true", help="Check selected model with synthetic text only")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    if args.check:
        if args.export or args.mode == "rules":
            parser.error("--check takes no export or --rules")
        flag = "--check" if args.mode == "apple" else "--check-openwhispr"
        subprocess.run(["bash", str(root / "blind.sh"), flag], check=True)
        return
    with tempfile.TemporaryDirectory() as folder:
        trial = Path(folder) / "trial"
        source = args.export
        if source is None:
            source = Path(folder) / "source.json"
            export_history(Path.home() / "Library/Application Support/Wispr Flow/flow.sqlite", source)
        subprocess.run(["bash", str(root / "blind.sh"), str(source), "dev", args.mode, str(trial)],
                       check=True, stdout=subprocess.DEVNULL)
        result = summarize(trial)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
