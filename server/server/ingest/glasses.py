"""Frames sent one at a time by the glasses, gathered into glasses uploads and turned into videos when they stop."""

import re
import subprocess
import time
import uuid
import wave
from datetime import UTC, datetime, timedelta
from pathlib import Path

import numpy as np

from server import db
from server.ingest import speech
from server.shared import storage
from server.shared.config import DATA_DIR

GLASSES_DIR = DATA_DIR / "glasses"
MAX_FRAME_BYTES = 2_000_000
MAX_SOUND_BYTES = 5_000_000
PART_GAP_SECONDS = 600
UPLOAD_NAME_PATTERN = re.compile(r"^[0-9a-f]{32}$")


def frame_name(started: float, taken: float) -> str:
    """Name a frame by the milliseconds between the upload's first frame and when this one was taken."""
    return f"{max(0, round((taken - started) * 1000)):09d}.jpg"


def claim_frame_path(conn, upload: str, taken: float | None) -> Path:
    """Count a frame in its upload and return where it belongs, by the time it was taken when that is known."""
    now = time.time()
    taken = now if taken is None else min(taken, now)
    name, started = db.note_frame(conn, upload, datetime.fromtimestamp(taken, UTC), datetime.fromtimestamp(now, UTC))

    return GLASSES_DIR / name / frame_name(started.timestamp(), taken)


def save_frame(conn, upload: str, jpeg: bytes, taken: float | None = None) -> Path:
    """Store one frame sent to the server under its upload."""
    path = claim_frame_path(conn, upload, taken)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(jpeg)

    storage.save(path)

    return path


def upload_slot(upload: str) -> dict:
    """Return a link the glasses can PUT their next frame to in R2, and its name."""
    name = uuid.uuid4().hex

    return {"upload_url": storage.upload_url(GLASSES_DIR / upload / f"{name}.pending"), "upload_name": name}


def accept_uploaded_frame(conn, upload: str, name: str, taken: float | None = None) -> Path | None:
    """Give a frame the glasses put in R2 its place in the upload, or None if it isn't there or is too big."""
    pending = GLASSES_DIR / upload / f"{name}.pending"
    size = storage.stored_size(pending)

    if size is None:
        return None

    if size > MAX_FRAME_BYTES:
        storage.delete_file(pending)
        return None

    path = claim_frame_path(conn, upload, taken)
    storage.copy(pending, path)
    storage.delete_file(pending)

    return path


def accept_uploaded_sound(upload: str, name: str, taken: float) -> Path | None:
    """File a stretch of the glasses' sound put in R2 under its upload, named by when it started, or None if it isn't there."""
    pending = GLASSES_DIR / upload / f"{name}.pending"
    size = storage.stored_size(pending)

    if size is None:
        return None

    if size > MAX_SOUND_BYTES:
        storage.delete_file(pending)
        return None

    path = GLASSES_DIR / upload / f"sound-{round(taken * 1000):015d}.m4a"
    storage.copy(pending, path)
    storage.delete_file(pending)

    return path


def part_sound(folder: Path, started: datetime, seconds: float, number: int) -> Path | None:
    """Lay the glasses' sound under one part as a WAV as long as the part, or None if none of it falls there."""
    track = np.zeros(round(seconds * speech.SAMPLE_RATE), dtype=np.float32)
    heard = False

    for sound in sorted(folder.glob("sound-*.m4a")):
        start = round((int(sound.stem.split("-")[1]) / 1000 - started.timestamp()) * speech.SAMPLE_RATE)
        samples = speech.load_audio(sound)
        begin, end = max(0, start), min(len(track), start + len(samples))

        if begin < end:
            track[begin:end] = samples[begin - start : end - start]
            heard = True

    if not heard:
        return None

    path = folder / f"sound-{number}.wav"

    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(speech.SAMPLE_RATE)
        out.writeframes((np.clip(track, -1, 1) * 32767).astype(np.int16).tobytes())

    return path


def frame_durations(names: list[str]) -> list[float]:
    """Return how long each frame should show: until the next one, and the last as long as the one before."""
    offsets = [int(Path(name).stem) / 1000 for name in names]
    gaps = [later - earlier for earlier, later in zip(offsets, offsets[1:])]

    return gaps + [gaps[-1] if gaps else 1.0]


def parts(names: list[str]) -> list[list[str]]:
    """Split a glasses upload's frame names wherever no photo came for a long while, so each part becomes its own recording."""
    groups: list[list[str]] = []
    last = None

    for name in sorted(names):
        offset = int(Path(name).stem) / 1000

        if last is None or offset - last > PART_GAP_SECONDS:
            groups.append([])

        groups[-1].append(name)
        last = offset

    return groups


def build_videos(folder: Path, started: datetime) -> list[Path]:
    """Join a glasses upload's frames into one MP4 per part, each keeping its frames' timing and the time it started."""
    storage.fetch_folder(folder)
    frame_parts = parts([path.name for path in folder.glob("*.jpg")])

    return [
        build_video(folder, frames, started + timedelta(seconds=int(Path(frames[0]).stem) / 1000), number)
        for number, frames in enumerate(frame_parts, start=1)
    ]


def build_video(folder: Path, frames: list[str], started: datetime, number: int) -> Path:
    """Join some of a glasses upload's frames into an MP4 that keeps their timing and the time the first was taken."""
    playlist = folder / f"frames-{number}.txt"
    lines = [f"file '{name}'\nduration {seconds:.3f}" for name, seconds in zip(frames, frame_durations(frames))]
    playlist.write_text("\n".join(lines + [f"file '{frames[-1]}'"]) + "\n")

    sound = part_sound(folder, started, sum(frame_durations(frames)), number)
    with_sound = ["-i", str(sound), "-map", "0:v", "-map", "1:a", "-c:a", "aac", "-b:a", "48k"] if sound else []

    video = folder / ("video.mp4" if number == 1 else f"video-{number}.mp4")
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-loglevel",
            "error",
            "-f",
            "concat",
            "-safe",
            "0",
            "-i",
            str(playlist),
            *with_sound,
            "-fps_mode",
            "vfr",
            "-c:v",
            "libx264",
            "-pix_fmt",
            "yuv420p",
            "-metadata",
            f"creation_time={started.astimezone().isoformat()}",
            str(video),
        ],
        check=True,
    )

    storage.save(video)

    return video
