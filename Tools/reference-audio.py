"""Private, resumable reference entry. Does not show either recognizer's text."""
import argparse
import audio_formats
import hashlib
import json
import os
import re
import stat
from pathlib import Path
import sqlite3
import subprocess
import tempfile


class ReferenceProblem(ValueError):
    """Messages safe to display without disclosing labels or identifiers."""


def read_object(output):
    def unique_fields(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise ReferenceProblem("Repeated key in reference file.")
        return result

    try:
        fd = os.open(output, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return {}
    except OSError:
        raise ReferenceProblem("Choose a readable reference file. Symbolic links are unsupported.") from None
    with os.fdopen(fd, encoding="utf-8") as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise ReferenceProblem("Choose a regular reference file.")
        refs = json.load(stream, object_pairs_hook=unique_fields)
    if not isinstance(refs, dict):
        raise ReferenceProblem("References must be a JSON object.")
    return refs


def read_references(output):
    refs = read_object(output)
    for key, value in refs.items():
        if not key.strip():
            raise ReferenceProblem("A reference identifier is empty.")
        if isinstance(value, str):
            value = {"spoken": value}
        if (not isinstance(value, dict) or set(value) - {"spoken", "clean", "audioSHA256"}
                or not isinstance(value.get("spoken"), str) or not value["spoken"].strip()
                or ("clean" in value and (not isinstance(value["clean"], str) or not value["clean"].strip()))
                or ("audioSHA256" in value and (not isinstance(value["audioSHA256"], str)
                    or not re.fullmatch(r"[0-9a-f]{64}", value["audioSHA256"])))):
            raise ReferenceProblem("Check reference format, spoken words, edited text and audio fingerprints.")
    return refs


def save_references(output, refs):
    tmp = tempfile.NamedTemporaryFile(dir=output.parent, mode="w", encoding="utf-8", delete=False)
    try:
        with tmp:
            json.dump(refs, tmp, ensure_ascii=False)
        os.replace(tmp.name, output)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def identifier(uid):
    return hashlib.sha256(uid.encode("utf-8")).hexdigest()


def mark_existing(db, output):
    # Include unfinished IDs as well. A recording that finishes indexing later
    # must not become a new test case. Stream one active blob at a time.
    ids, audio = set(), set()
    for uid, blob in db.execute("SELECT transcriptEntityId, audio FROM History WHERE isArchived=0"):
        if not isinstance(uid, str) or not uid.strip():
            raise ReferenceProblem("Missing recording identifier.")
        ids.add(identifier(uid))
        if isinstance(blob, bytes) and blob:
            audio.add(hashlib.sha256(blob).hexdigest())
    with os.fdopen(os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o400), "w") as stream:
        json.dump({"ids": sorted(ids), "audio": sorted(audio)}, stream)
    print(f"Marked {len(ids)} existing entries. Use --since with this private file.")


def read_marker(path):
    marker = read_object(path)
    if (marker.keys() != {"ids", "audio"} or any(
            not isinstance(group, list) or any(
                not isinstance(item, str) or not re.fullmatch(r"[0-9a-f]{64}", item)
                for item in group)
            for group in marker.values())):
        raise ReferenceProblem("Provide the private file created with --mark-existing.")
    return set(marker["ids"]), set(marker["audio"])


ELIGIBLE = """isArchived=0 AND length(audio)>0 AND trim(asrText) <> ''
              AND trim(formattedText) <> ''"""


def recording(db, rowid, uid):
    row = db.execute(f"""SELECT audio FROM History
                         WHERE rowid=? AND transcriptEntityId=? AND {ELIGIBLE}""",
                     (rowid, uid)).fetchone()
    if not row:
        raise ReferenceProblem("Cannot verify the selected recording. Check local history.")
    return row[0]


def run(db, output, limit, play, ask=input, *, since=None):
    refs = read_references(output)
    old, seen = read_marker(since) if since else (set(), set())
    rows = {}
    for uid, rowid in db.execute(f"""SELECT transcriptEntityId, rowid FROM History
                                    WHERE {ELIGIBLE} ORDER BY transcriptEntityId"""):
        if not isinstance(uid, str) or not uid.strip() or uid in rows:
            raise ReferenceProblem("Missing or repeated eligible recording identifier.")
        if identifier(uid) not in old:
            rows[uid] = rowid

    # Check the whole saved cohort before playback, even when the limit is met.
    # Legacy labels can suppress repeats but cannot establish a historical binding.
    for uid, ref in refs.items():
        bound = isinstance(ref, dict) and "audioSHA256" in ref
        if since and not bound:
            raise ReferenceProblem("Start a new reference file for fresh recordings.")
        if uid not in rows:
            raise ReferenceProblem("A previously labelled recording is no longer eligible.")
        saved = recording(db, rows[uid], uid)
        if not isinstance(saved, bytes):
            if bound:
                raise ReferenceProblem("Cannot verify previously labelled audio.")
            continue
        digest = hashlib.sha256(saved).hexdigest()
        if bound and digest != ref["audioSHA256"]:
            raise ReferenceProblem("Previously labelled audio has changed. Review the references.")
        if digest in seen:
            raise ReferenceProblem("The saved references contain duplicate recordings.")
        seen.add(digest)

    for uid, rowid in rows.items():
        if len(refs) >= limit:
            break
        if uid in refs:
            continue
        blob = recording(db, rowid, uid)
        if not isinstance(blob, bytes):
            continue
        digest = hashlib.sha256(blob).hexdigest()
        if digest in seen:
            print("Duplicate recording. Skipping.")
            continue
        seen.add(digest)
        fmt = audio_formats.kind(blob)
        if not fmt:
            print("Unknown audio format. Skipping.")
            continue
        with tempfile.TemporaryDirectory() as folder:
            if fmt in ("ogg","webm"):
                clip = Path(folder)/"clip.wav"
                if not audio_formats.convert(blob,clip):
                    print("Cannot decode compressed clip. Check local ffmpeg.")
                    continue
            else:
                clip = Path(folder)/("clip."+fmt)
                clip.write_bytes(blob)
            clip.chmod(0o600)
            while True:
                if not play(str(clip)):
                    spoken = ""
                    break
                spoken = ask("Literal words (/r replay, /q quit, Enter skips): ").strip()
                if spoken != "/r":
                    break
        if spoken == "/q":
            break
        if not spoken:
            continue
        clean = ask("Desired text (type \\n for line breaks, Enter to skip): ").strip()
        clean = clean.replace("\\n", "\n").strip()
        if not clean:
            continue
        refs[uid] = {"spoken": spoken, "clean": clean, "audioSHA256": digest}
        save_references(output, refs)
        print(f"{len(refs)} saved.")
    print(f"{len(refs)} reference entries. Keep this file private.")
    return len(refs) >= limit


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--validate", action="store_true", help="Validate a reference file without opening history")
    modes.add_argument("--mark-existing", action="store_true", help="Save fingerprints of active history and exit")
    modes.add_argument("--since", type=Path, metavar="MARKER", help="Exclude IDs and audio from --mark-existing")
    parser.add_argument("--limit",type=int,default=100)
    args = parser.parse_args()
    if args.limit < 1:
        parser.error("Use a positive limit.")
    database = Path.home() / "Library/Application Support/Wispr Flow/flow.sqlite"
    try:
        if args.validate:
            if not read_references(args.output):
                raise ReferenceProblem("Provide a nonempty reference file.")
            raise SystemExit(0)
        with sqlite3.connect(database.as_uri()+"?mode=ro", uri=True) as connection:
            if args.mark_existing:
                mark_existing(connection, args.output)
            elif not run(connection, args.output, args.limit,
                         lambda path: subprocess.run(["/usr/bin/afplay", path]).returncode == 0,
                         since=args.since):
                raise SystemExit("Paused below the requested limit. Rerun to resume.")
    except FileExistsError:
        raise SystemExit("Choose a new marker path. Existing files will not be replaced.") from None
    except ReferenceProblem as error:
        raise SystemExit(str(error)) from None
    except (OSError, sqlite3.Error, ValueError, EOFError):
        raise SystemExit("Check local history, reference JSON and file permissions.") from None
