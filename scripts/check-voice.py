"""Exercise local Parakeet twice with synthetic speech, without microphone access."""
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import time
import wave

with tempfile.TemporaryDirectory() as directory:
    source = Path(directory) / "voice.aiff"
    wav = source.with_suffix(".wav")
    subprocess.run(["say", "-o", source, "The meeting starts at nine tomorrow morning."], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", source, wav], check=True)
    with wave.open(str(wav)) as recording:
        samples = recording.readframes(recording.getnframes())
    frame = struct.pack("<I", len(samples)//2) + samples
    start = time.monotonic()
    result = subprocess.run([sys.argv[1], "--transcribe"], input=frame * 2, stdout=subprocess.PIPE,
                            timeout=45, check=True)
    lines = [json.loads(line) for line in result.stdout.splitlines()]
    assert len(lines) == 2 and all("tomorrow morning" in line.lower() for line in lines), lines
    print(lines, round(time.monotonic() - start, 3), "seconds including model load")
    app = Path(sys.argv[1]).with_name("switcharoo")
    via_app = subprocess.check_output([app, "--voice-check"], input=samples, timeout=45)
    assert json.loads(via_app) == lines[0]
    print("Swift to bundled voice helper passed")
