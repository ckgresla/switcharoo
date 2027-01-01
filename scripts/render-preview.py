"""Encode the short README loop with a per-frame palette for soft shadows."""
from pathlib import Path
import sys

from PIL import Image


def render(directory: Path, output: Path) -> None:
    frames, delays = [], []
    for path in sorted(directory.glob("*.png"), key=lambda p: int(p.stem.split("-")[0])):
        with Image.open(path) as image:
            frames.append(image.convert("RGB").quantize(colors=256, dither=Image.Dither.NONE))
        delays.append(int(path.stem.split("-")[1]))
    frames[0].save(output, save_all=True, append_images=frames[1:], duration=delays, loop=0, optimize=True)
    with Image.open(output) as loop:
        assert loop.size == (768, 432) and loop.info["loop"] == 0
        elapsed = 0
        for index in range(loop.n_frames):
            loop.seek(index)
            loop.load()
            elapsed += loop.info["duration"]
        assert elapsed == sum(delays)
        print(f"Verified {loop.n_frames} preview frames spanning {elapsed / 1000:.2f} seconds")


if __name__ == "__main__":
    render(Path(sys.argv[1]), Path(sys.argv[2]))
