"""Local-only decoding for Wispr history and reference playback."""
from pathlib import Path
import shutil
import subprocess
import sys


def kind(blob):
    headers = {b"RIFF":"wav", b"caff":"caf", b"fLaC":"flac",
               b"OggS":"ogg", b"\x1aE\xdf\xa3":"webm"}
    if blob[4:8] == b"ftyp":
        return "m4a"
    if blob.startswith(b"ID3"):
        return "mp3"
    if len(blob) >= 2 and blob[0] == 255 and blob[1] & 224 == 224:
        if blob[1] & 6 == 2:
            return "mp3"
        if blob[1] & 14 == 0:
            return "aac"
    return headers.get(blob[:4])


def convert(blob, output):
    fmt = {"webm":"matroska", "ogg":"ogg"}.get(kind(blob))
    decoder = shutil.which("ffmpeg")
    if not fmt or not decoder:
        return False
    try:
        result = subprocess.run([decoder, "-nostdin", "-v", "error", "-n",
            "-protocol_whitelist", "pipe", "-f", fmt, "-i", "pipe:0",
            "-map", "0:a:0", "-ac", "1", "-ar", "16000",
            "-c:a", "pcm_s16le", "-f", "wav", str(output)],
            input=blob, stderr=subprocess.DEVNULL, timeout=60)
        return result.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


if __name__ == "__main__":
    sys.exit(0 if convert(Path(sys.argv[1]).read_bytes(), Path(sys.argv[2])) else 1)
