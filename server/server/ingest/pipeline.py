"""Run every step on a recording: frames, transcript, captions, faces, place and rooms, then everything after captions.

uv run python -m server.ingest.pipeline path/to/video.mov --frames-per-minute 30
"""

import argparse
import sys
from collections.abc import Callable
from pathlib import Path

from server import db, voices
from server.shared.config import FRAMES_PER_MINUTE
from server.ingest import places
from server.ingest import after_captions, captions, faces, recording, transcript

STEPS = ("Picking frames", "Transcribing", "Describing frames", "Finding faces", "Finding rooms", "Building facts")


def process(
    video: Path,
    frames_per_minute: float = FRAMES_PER_MINUTE,
    extras: dict[str, Path] | None = None,
    replace: bool = False,
    reuse_frames: bool = False,
    place_id: int | None = None,
    source: str | None = None,
    on_step: Callable[[str], None] = lambda step: None,
) -> str:
    """Turn a video into a searchable recording and return its id."""
    on_step(STEPS[0])
    recording_dir = recording.ingest(
        video,
        frames_per_minute=frames_per_minute,
        replace=replace,
        extras=extras,
        reuse_frames=reuse_frames,
        source=source,
    )
    recording_id = recording_dir.name

    with db.connect() as conn:
        db.save_recording(conn, recording_dir)
        db.locate_from_phone(conn, recording_id)
        conn.commit()

        on_step(STEPS[1])
        transcript.transcribe_recording(conn, recording_id, redo=replace and not reuse_frames)
        voices.spread_names(conn, recording_id)
        conn.commit()

        on_step(STEPS[2])
        captions.caption_recording(conn, recording_id)
        conn.commit()

        on_step(STEPS[3])
        faces.find_faces(conn, recording_id)

        on_step(STEPS[4])
        if not reuse_frames or db.recording_place(conn, recording_id) is None:
            places.assign_place(conn, recording_id, recording_dir, place_id)

        places.label_rooms(conn, recording_id)
        conn.commit()

        on_step(STEPS[5])
        after_captions.build_after_captions(conn, recording_id)

    return recording_id


def main() -> int:
    parser = argparse.ArgumentParser(description="Run every step on a recording.")
    parser.add_argument("video", type=Path)
    parser.add_argument("--frames-per-minute", type=float)
    parser.add_argument("--replace", action="store_true", help="rebuild the recording if it already exists")
    args = parser.parse_args()

    rate = recording.saved_frames_per_minute() if args.frames_per_minute is None else args.frames_per_minute

    try:
        recording_id = process(args.video, rate, replace=args.replace, on_step=lambda step: print(f"{step}…"))
    except recording.IngestError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1

    print(f"Done: recording {recording_id}.")

    return 0


if __name__ == "__main__":
    sys.exit(main())
