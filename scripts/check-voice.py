"""Exercise local Parakeet twice with synthetic speech, without microphone access."""
import json
import os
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
    live = subprocess.check_output([app, "--voice-check", "--live"], input=samples, timeout=45)
    assert json.loads(live) == lines[0]
    print("Live speech appeared before stop and only the complete utterance was saved")
    vocab = json.dumps(dict(language="en", words=["MeetIng"], fillers=["tomorrow"], clean=True)).encode()
    packet = struct.pack("<I", len(vocab)) + vocab + frame
    cleaned = json.loads(subprocess.check_output([sys.argv[1], "--dictate"], input=packet, timeout=45))
    assert "MeetIng" in cleaned and "tomorrow" not in cleaned.lower(), cleaned
    print("Handy word correction and filler filtering passed")

    if os.environ.get("LONG_VOICE_TEST") == "1":
        # Quiet intervals let the same pause detector as the microphone split the stream.
        block = samples + bytes(32_000 * 2)
        duration = 208
        repeats = (duration * 32_000) // len(block)
        speech = (block * (repeats + 1))[:duration * 32_000]
        recovered = json.loads(subprocess.check_output([app, "--voice-check"], input=speech, timeout=125))
        matches = recovered.lower().count("tomorrow morning")
        assert matches >= 0.85 * repeats, (matches, repeats)
        print(f"{duration}s dictation saved and reopened with {matches} matching phrases")
