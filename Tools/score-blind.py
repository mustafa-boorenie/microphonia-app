"""Score sealed paired ratings without printing any private text."""
import argparse, collections, json, math, os, random
from pathlib import Path

from trial_metadata import check_metadata


def indexed(path):
    rows = json.loads(Path(path).read_text())
    if not isinstance(rows, list) or any(type(row["id"]) is not int for row in rows):
        raise ValueError("Invalid case IDs")
    index = {row["id"]: row for row in rows}
    if not index or len(rows) != len(index):
        raise ValueError("Empty or duplicate cases")
    return index


def is_audio_panel(keys):
    scopes = {key.get("scope") for key in keys.values()}
    if scopes == {None}:
        return False
    if scopes != {"endToEnd"}:
        raise ValueError("Mixed or invalid review scope")
    return True


def paired_text(folder):
    keys = indexed(folder / "key.json")
    if is_audio_panel(keys):
        raise ValueError("Audio comparisons require independent ratings for all clips")
    rows = indexed(folder / "review.json")
    if keys.keys() != rows.keys():
        raise ValueError("Incomplete trial")
    result = {}
    for i, row in rows.items():
        check_metadata(keys[i])
        raw = row["input"]
        if (type(i) is not int or not isinstance(raw, str) or not raw.strip() or raw in result
                or not all(isinstance(row[k], str) for k in ("a", "b"))):
            raise ValueError("Invalid or duplicate input")
        side = keys[i]["candidate"]
        reference = row["b" if side == "a" else "a"]
        result[raw] = (i, side, row[side], reference)
    return result


def changes(folder, old, sealed):
    """Keep the original vote for every unchanged pair in a development rerun."""
    score(old, sealed)  # Validate all old ratings, including the ones being replaced.
    prior, current = paired_text(old), paired_text(folder)
    if prior.keys() != current.keys():
        raise ValueError("Different cohorts")
    ratings = indexed(sealed)
    carried, fresh = {}, []
    for raw, (i, side, text, reference) in current.items():
        old_id, old_side, old_text, old_reference = prior[raw]
        if reference != old_reference:
            raise ValueError("Different comparator")
        if text != old_text:
            other = "b" if side == "a" else "a"
            # Even property order must be independent of the hidden candidate side.
            pair = {side: text, other: reference}
            fresh.append({"id": i, "input": raw, "a": pair["a"], "b": pair["b"]})
            continue
        flip = {"a": "b", "b": "a"} if side != old_side else {}
        vote = ratings[old_id]
        carried[i] = {"id": i, **{k: flip.get(vote[k], vote[k]) for k in ("winner", "critical")}}
    return carried, fresh


def record_preference(counts, side, winner, critical):
    counts["tie" if winner == "tie" else "win" if winner == side else "loss"] += 1
    counts["bothCritical"] += critical == "both"
    counts["candidateOnlyCritical"] += critical == side
    counts["referenceOnlyCritical"] += critical in ("a", "b") and critical != side
    counts["candidateCritical"] += critical in (side, "both")
    counts["referenceCritical"] += critical in ("both", "a" if side == "b" else "b")


def score(folder, votes, previous=None, *, save_votes=None):
    keys = indexed(folder / "key.json")
    review = indexed(folder / "review.json")
    ratings = indexed(votes) if votes else {}
    if previous:
        carried, _ = changes(folder, *previous)
        if carried.keys() & ratings.keys():
            raise ValueError("Unchanged pairs cannot be rerated")
        ratings.update(carried)
    if keys.keys() != review.keys() or keys.keys() != ratings.keys():
        raise ValueError("Missing or unexpected cases")
    counts = collections.Counter()
    if previous:
        counts["carriedRatings"] = len(carried)
    engines = collections.Counter()
    audio = is_audio_panel(keys)
    lengths = collections.defaultdict(collections.Counter)
    timings = []
    for i, key in keys.items():
        check_metadata(key)
        left, right = review[i]["a"], review[i]["b"]
        winner = ratings[i]["winner"]
        critical = ratings[i]["critical"]
        side = key["candidate"]
        if side not in ("a","b") or winner not in ("a","b","tie") or critical not in ("a","b","both","none"):
            raise ValueError("Unknown vote")
        if left == right and (winner != "tie" or critical in ("a","b")):
            raise ValueError("Inconsistent rating for identical answers")
        record_preference(counts, side, winner, critical)
        counts["identical"] += left == right
        if audio:
            raw = review[i]["input"]
            if not isinstance(raw, str) or not raw.strip():
                raise ValueError("Missing spoken reference")
            group = "upTo20Words" if len(raw.split()) <= 20 else "over20Words"
            record_preference(lengths[group], side, winner, critical)
        timings.append(key["milliseconds"])
        engines[key["engine"]] += 1
    timings.sort()
    n = len(timings)
    credit = (counts["win"] + counts["tie"] / 2) / n
    lower = None
    if n >= 2:
        rng = random.Random(1701)
        values = [1.] * counts["win"] + [.5] * counts["tie"] + [0.] * counts["loss"]
        lower = sorted(sum(rng.choices(values,k=n))/n for _ in range(10000))[499]
    if save_votes is not None:
        # Keep the new trial's orientation. Drop comments and all other
        # free text, and never replace an existing set of locked ratings.
        rows = [{k: ratings[i][k] for k in ("id", "winner", "critical")} for i in review]
        fd = os.open(save_votes, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o400)
        with os.fdopen(fd, "w", encoding="utf-8") as output:
            json.dump(rows, output)
    if audio:
        for bucket in lengths.values():
            bucket["n"] = bucket["win"] + bucket["tie"] + bucket["loss"]
            bucket["preferenceCredit"] = (bucket["win"] + bucket["tie"] / 2) / bucket["n"]
        counts["scope"] = "endToEnd"
        counts["bySpokenLength"] = dict(lengths)
    return dict(counts, n=n, preferenceCredit=credit, preferenceLower95=lower, engines=engines, cleanupMedianMs=timings[(n-1)//2],
                cleanupP95Ms=timings[math.ceil(n*.95)-1])


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("folder",type=Path)
    cli.add_argument("votes", type=Path, nargs="?")
    cli.add_argument("--previous", nargs=2, type=Path, metavar=("OLD_TRIAL", "SEALED_VOTES"))
    mode = cli.add_mutually_exclusive_group()
    mode.add_argument("--prepare-changes", type=Path, metavar="NEW_REVIEW_FILE")
    mode.add_argument("--save-votes", type=Path, metavar="NEW_LOCKED_FILE",
                      help="Save checked votes for this entire trial, including reused ratings")
    args = cli.parse_args()
    try:
        if args.prepare_changes:
            if not args.previous or args.votes:
                cli.error("Use --previous with --prepare-changes and omit the new votes.")
            carried, fresh = changes(args.folder, *args.previous)
            if fresh:
                os.umask(0o077)
                with args.prepare_changes.open("x", encoding="utf-8") as output:
                    json.dump(fresh, output, ensure_ascii=False)
            print(f"Carried {len(carried)} ratings. New pairs to review: {len(fresh)}.")
        else:
            print(json.dumps(score(args.folder, args.votes, args.previous,
                                   save_votes=args.save_votes), indent=2))
    except FileExistsError:
        cli.error("Choose a new output file. Existing files will not be replaced.")
    except (ValueError, OSError, TypeError, KeyError, AttributeError, OverflowError):
        cli.error("Invalid or incomplete review, keys or votes.")
