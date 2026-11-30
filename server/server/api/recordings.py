"""Recordings: the list, one recording's page, and its audio, video, path, mesh and images."""

import io
import math
import re
import wave
from datetime import datetime

import psycopg
from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import Response

from server import db
from server.jobs import jobs
from server.shared import storage
from server.ingest.poses import load_poses, thin
from server.ingest.recording import MAX_FRAMES_PER_MINUTE
from server.shared.gps import place_for
from server.shared.files import MOMENTS_DIR, manifest_of, video_path
from server.ingest.thumbs import thumb_path
from server.api.shared import (
    MAX_CLIP_SECONDS,
    Rate,
    connection,
    fact_json,
    frame_json,
    image_url,
    redirect_to_stored,
    video_type,
)

router = APIRouter()


RECORDINGS_PAGE = 50


@router.get("/moments")
def recordings(
    before: datetime | None = None,
    limit: int = Query(RECORDINGS_PAGE, ge=1, le=500),
    conn: psycopg.Connection = Depends(connection),
) -> list[dict]:
    """List recordings newest first, a page at a time: those that started before `before`, if given."""
    places = db.gps_places(conn)
    page = db.list_recordings(conn, before, limit)
    covers = db.covers(conn, [row[0] for row in page])

    return [
        {
            "id": recording_id,
            "source": source,
            "started_at": started_at,
            "duration_seconds": duration,
            "frames": frames,
            "has_sound": has_sound,
            "place": filed or place_for(lat, lon, places),
            "cover": image_url(covers.get(recording_id)),
            "title": title,
        }
        for recording_id, source, started_at, duration, frames, has_sound, lat, lon, title, filed in page
    ]


def without_place(text: str) -> str:
    """Return a scene's text without the room and place the search index adds to its end."""
    return re.sub(r"(\s+(Room:|At) [^.]+\.)+$", "", text)


@router.get("/moments/{recording_id}")
def recording(recording_id: str, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Return one recording's frames, transcript and scenes for the timeline."""
    if not db.recording_start_and_location(conn, recording_id):
        raise HTTPException(404, "no such recording")

    title, overview = db.recording_overview(conn, recording_id)
    scenes = db.scene_facts(conn, recording_id)
    titles = db.scene_titles(conn, recording_id)

    return {
        "id": recording_id,
        "title": title,
        "overview": overview,
        "chapters": [
            {
                "id": fact["id"],
                "start": fact["offset_seconds"],
                "end": fact["end_offset_seconds"],
                "title": titles.get(fact["id"]),
                "text": without_place(fact["text"]),
            }
            for fact in scenes
        ],
        "frames": [frame_json(frame) for frame in db.captioned_frames(conn, recording_id)],
        "transcript": db.transcript_lines(conn, recording_id),
        "summaries": [fact_json(fact) for fact in scenes],
        **db.kept_files(conn, recording_id),
        "place": db.recording_place(conn, recording_id),
    }


WAV_HEADER_BYTES = 4096


def wav_layout(header: bytes) -> tuple[int, int, int, int, int]:
    """Read a WAV header: return channels, frame rate, bytes per sample, where the sound starts and how many bytes it has."""
    position, channels, rate, width = 12, 1, 0, 2

    while position + 8 <= len(header):
        name, size = header[position : position + 4], int.from_bytes(header[position + 4 : position + 8], "little")

        if name == b"fmt ":
            channels = int.from_bytes(header[position + 10 : position + 12], "little")
            rate = int.from_bytes(header[position + 12 : position + 16], "little")
            width = int.from_bytes(header[position + 22 : position + 24], "little") // 8
        elif name == b"data":
            return channels, rate, width, position + 8, size

        position += 8 + size + size % 2

    raise ValueError("no sound in this WAV header")


def audio_clip(read, start: float, end: float) -> bytes:
    """Return the part of a WAV file between two times as a WAV file of its own, reading only the bytes it needs."""
    channels, rate, width, data_start, data_size = wav_layout(read(0, WAV_HEADER_BYTES - 1))
    block = channels * width
    frames = data_size // block
    first = min(max(0, int(start * rate)), frames)
    last = min(max(first, int(end * rate)), frames)
    sound = read(data_start + first * block, data_start + last * block - 1) if last > first else b""

    out = io.BytesIO()

    with wave.open(out, "wb") as clip:
        clip.setnchannels(channels)
        clip.setsampwidth(width)
        clip.setframerate(rate)
        clip.writeframes(sound)

    return out.getvalue()


@router.get("/moments/{recording_id}/audio")
def audio(recording_id: str, start: float, end: float) -> Response:
    """Return what was heard between two offsets in a recording, as WAV."""
    if not 0 <= start < end or end - start > MAX_CLIP_SECONDS:
        raise HTTPException(422, f"start and end must be 0 or more and at most {MAX_CLIP_SECONDS} s apart")

    file = (MOMENTS_DIR / recording_id / "audio.wav").resolve()

    if not file.is_relative_to(MOMENTS_DIR) or not storage.exists(file):
        raise HTTPException(404, "no sound for this recording")

    return Response(
        audio_clip(lambda first, last: storage.read_range(file, first, last), start, end), media_type="audio/wav"
    )


@router.get("/moments/{recording_id}/path")
def recording_path(recording_id: str) -> dict:
    """Return where the phone went during a recording: [seconds, x, y, z, yaw] in metres and radians."""
    poses_file = (MOMENTS_DIR / recording_id / "poses.json").resolve()

    if not poses_file.is_relative_to(MOMENTS_DIR) or storage.local_copy(poses_file) is None:
        return {"points": []}

    return {"points": thin(load_poses(poses_file))}


@router.get("/moments/{recording_id}/mesh")
def recording_mesh(recording_id: str) -> Response:
    """Return the mesh the phone's lidar captured during a recording, as OBJ."""
    mesh = (MOMENTS_DIR / recording_id / "mesh.obj").resolve()

    if not mesh.is_relative_to(MOMENTS_DIR):
        raise HTTPException(404, "no mesh for this recording")

    return redirect_to_stored(mesh, "model/obj")


def check_higher(recording_id: str, frames_per_minute: float) -> None:
    """Refuse a rate that isn't higher than the recording's current one: frames already paid for are kept."""
    current = manifest_of(recording_id).get("frames_per_minute") or 0

    if not current < frames_per_minute <= MAX_FRAMES_PER_MINUTE:
        raise HTTPException(422, f"choose more than {current:g} and at most {MAX_FRAMES_PER_MINUTE} frames a minute")


@router.get("/moments/{recording_id}/reprocess-estimate")
def reprocess_estimate(
    recording_id: str, frames_per_minute: float, conn: psycopg.Connection = Depends(connection)
) -> dict:
    """Say how many new frames a rate would add and what describing them would cost."""
    path = video_path(recording_id)

    if path is None:
        raise HTTPException(404, "this recording's video wasn't kept, so it can't be reprocessed")

    check_higher(recording_id, frames_per_minute)

    manifest = manifest_of(recording_id)
    slots = math.ceil(manifest.get("duration_seconds", 0) * frames_per_minute / 60)
    kept = min(len(manifest.get("frames", [])), slots)

    return {
        "frames": slots,
        "new_frames": slots - kept,
        "kept_captions": kept,
        "usd": round((slots - kept) * per_frame, 4)
        if (per_frame := db.average_caption_cost(conn)) is not None
        else None,
    }


@router.post("/moments/{recording_id}/reprocess")
def reprocess(recording_id: str, body: Rate, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Rebuild a recording at a different frames per minute, in the background."""
    if video_path(recording_id) is None:
        raise HTTPException(404, "this recording's video wasn't kept, so it can't be reprocessed")

    check_higher(recording_id, body.frames_per_minute)
    task = {"kind": "reprocess", "recording_id": recording_id, "frames_per_minute": body.frames_per_minute}
    job_id = db.new_job(conn, body.frames_per_minute, task)
    db.update_job(conn, job_id, recording_id=recording_id, step="Waiting")
    jobs.start_job(conn, job_id)

    return {"id": job_id, "status": "processing"}


@router.get("/moments/{recording_id}/video")
def recording_video(recording_id: str) -> Response:
    """Stream a recording's original video."""
    path = video_path(recording_id, download=False)

    if path is None:
        raise HTTPException(404, "no video for this recording")

    return redirect_to_stored(path, video_type(path))


@router.get("/moments/{recording_id}/video/link")
def recording_video_link(recording_id: str) -> dict:
    """Return a short-lived link that plays a recording's video straight from R2."""
    path = video_path(recording_id, download=False)

    if path is None:
        raise HTTPException(404, "no video for this recording")

    return {"url": storage.download_url(path, video_type(path), seconds=3600)}


@router.get("/images/{path:path}")
def image(path: str, size: str | None = None) -> Response:
    """Serve one frame's JPEG, or its small copy when size is small."""
    file = (MOMENTS_DIR / path).resolve()

    if not file.is_relative_to(MOMENTS_DIR) or file.suffix != ".jpg":
        raise HTTPException(404, "no such image")

    return redirect_to_stored(thumb_path(file) if size == "small" else file, "image/jpeg")
