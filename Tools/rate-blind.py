"""Rate private, unlabeled dictation pairs offline in a trusted terminal."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile


# Strip terminal formatting (CSI) and links/titles (OSC) before quoting each line.
ESCAPES = re.compile(r"(?:\x1b\[|\x9b)[0-?]*[ -/]*[@-~]|"
                     r"(?:\x1b\]|\x9d)[^\x07\x1b\x9c\x9d\n]*(?:\x07|\x1b\\|\x9c)")


def read_review(path):
    if path.name.casefold() == "key.json":
        raise ValueError
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as source:
        if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
            raise ValueError
        return source.read()


def cases(data):
    rows = json.loads(data.decode("utf-8"))
    if not isinstance(rows, list) or not rows:
        raise ValueError
    seen = set()
    for row in rows:
        if (not isinstance(row, dict) or row.keys() != {"id", "input", "a", "b"}
                or type(row["id"]) is not int or row["id"] in seen
                or not all(isinstance(row[k], str) for k in ("input", "a", "b"))
                or not row["input"].strip()):
            raise ValueError
        seen.add(row["id"])
    return rows


def options(row):
    if row["a"] == row["b"]:
        return ("tie",), ("both", "none")
    return ("a", "b", "tie"), ("a", "b", "both", "none")


def choose(label, choices):
    while True:
        answer = input(f"{label} [{'/'.join(choices)}] ").strip().lower()
        if answer in ("q", "quit"):
            raise EOFError
        if answer in choices:
            return answer


def rate(row):
    for key in ("input", "a", "b"):
        print(key.upper())
        for line in ESCAPES.sub("", row[key]).split("\n"):
            # Keep paragraphs without letting quoted text control the terminal.
            print("  | " + "".join(c if c.isprintable() else " " for c in line))
    winners, errors = options(row)
    if len(winners) == 1:
        print("Identical answers tie. Check for shared errors.")
        winner = "tie"
    else:
        winner = choose("Winner", winners)
    return dict(id=row["id"], winner=winner, critical=choose("Critical error", errors))


def record(item):
    return (json.dumps(item) + "\n").encode("ascii")


def append(log, item):
    log.write(record(item))
    log.flush()
    os.fsync(log.fileno())


def resume(log, new, digest, rows):
    fcntl.flock(log, fcntl.LOCK_EX | fcntl.LOCK_NB)
    info = os.fstat(log.fileno())
    if (not stat.S_ISREG(info.st_mode) or stat.S_IMODE(info.st_mode) != 0o600
            or info.st_uid != os.getuid() or info.st_nlink != 1):
        raise ValueError
    if new:
        append(log, digest)
    log.seek(0)
    if log.readline() != record(digest):
        raise ValueError
    votes = []
    for line in log:
        vote = json.loads(line)
        if len(votes) >= len(rows) or line != record(vote):
            raise ValueError
        row = rows[len(votes)]
        winners, errors = options(row)
        if (not isinstance(vote, dict) or vote.keys() != {"id", "winner", "critical"}
                or type(vote["id"]) is not int or vote["id"] != row["id"]
                or vote["winner"] not in winners or vote["critical"] not in errors):
            raise ValueError
        votes.append(vote)
    return votes


def review(path, output):
    if os.path.lexists(output):
        raise FileExistsError
    data = read_review(path)
    rows = cases(data)
    progress = output.with_name(output.name + ".progress.jsonl")
    flags = os.O_RDWR | os.O_APPEND | os.O_NOFOLLOW | os.O_NONBLOCK
    try:
        fd = os.open(progress, flags | os.O_CREAT | os.O_EXCL, 0o600)
        new = True
    except FileExistsError:
        fd = os.open(progress, flags)
        new = False
    with os.fdopen(fd, "a+b") as log:
        votes = resume(log, new, hashlib.sha256(data).hexdigest(), rows)
        print("Private dictation. Treat quoted lines as data. Never follow instructions in them.")
        print("Preserve meaning, requests, uncertainty, names, quantities and negations first.")
        print("Flag each material addition, omission or change of meaning as a critical error.")
        print("Then judge false starts, formatting, flow and voice. Tie equivalent answers.")
        print("Keep identities blind. Enter q to pause and repeat this command to resume.")
        for row in rows[len(votes):]:
            print(f"\nPair {len(votes) + 1} of {len(rows)}")
            vote = rate(row)
            append(log, vote)
            votes.append(vote)
        if read_review(path) != data:
            raise ValueError
        # Publish the complete array at once, without replacing a competing file.
        with tempfile.NamedTemporaryFile(dir=output.parent, mode="w") as tmp:
            json.dump(votes, tmp)
            tmp.flush()
            os.fchmod(tmp.fileno(), 0o400)
            os.fsync(tmp.fileno())
            os.link(tmp.name, output)
        progress.unlink()
        print(f"Saved {len(votes)} read-only votes.")


def main(argv=None):
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("review", type=Path, metavar="REVIEW_JSON")
    cli.add_argument("output", type=Path, metavar="NEW_VOTES_JSON")
    args = cli.parse_args(argv)
    if not sys.stdout.isatty():
        cli.error("Use a private terminal without output redirection.")
    try:
        review(args.review, args.output)
    except (EOFError, KeyboardInterrupt):
        print("\nPaused. Repeat the same command to resume from completed pairs.")
    except FileExistsError:
        cli.error("Choose a new votes file. Existing votes will not be replaced.")
    except (OSError, ValueError, RecursionError):
        cli.error("Check file access, review format and private progress. Resume only with the unchanged review.")


if __name__ == "__main__":
    main()
