"""The glasses: photos arriving, glasses uploads ending, firmware and status."""

import json
import pathlib
import re
from datetime import datetime

import psycopg
from fastapi import APIRouter, Depends, Header, HTTPException, Request, WebSocket
from pydantic import BaseModel, Field

from server import db, live
from server.ingest import glasses
from server.jobs import jobs
from server.shared import storage
from server.shared.config import DATA_DIR
from server.api.shared import UPLOAD_ID_PATTERN, connection, current_settings

router = APIRouter()

PHOTOS_MISSED_BEFORE_QUIET = 3
PHOTO_PATTERN = re.compile(r"^[A-Za-z0-9-]+/\d{9}\.jpg$")


@router.post("/glasses/frames")
async def glasses_frame(
    request: Request,
    x_recording: str = Header(...),
    x_uploaded: str | None = Header(default=None),
    x_taken: float | None = Header(default=None),
    conn: psycopg.Connection = Depends(connection),
) -> dict:
    """Take one frame from the glasses, sent here or put in R2 first, and reply with the settings and the next link."""
    if not UPLOAD_ID_PATTERN.match(x_recording):
        raise HTTPException(422, "X-Recording must be letters, digits and dashes")

    if x_uploaded is not None:
        if not glasses.UPLOAD_NAME_PATTERN.match(x_uploaded):
            raise HTTPException(422, "X-Uploaded must name an upload link this server gave out")

        path = glasses.accept_uploaded_frame(conn, x_recording, x_uploaded, taken=x_taken)

        if path is None:
            raise HTTPException(404, "that frame isn't in storage, or is over 2 MB")
    else:
        jpeg = await request.body()

        if not jpeg.startswith(b"\xff\xd8") or len(jpeg) > glasses.MAX_FRAME_BYTES:
            raise HTTPException(422, "the body must be one JPEG under 2 MB")

        path = glasses.save_frame(conn, x_recording, jpeg, taken=x_taken)

    if db.end_older_glasses_uploads(conn, x_recording):
        conn.commit()
        jobs.process_ended_glasses_uploads()

    return {
        "recording": x_recording,
        "frame": path.name,
        "photo": path.relative_to(glasses.GLASSES_DIR).as_posix(),
        **current_settings(conn).model_dump(),
        **glasses.upload_slot(x_recording),
    }


@router.post("/glasses/audio")
def glasses_audio(
    x_recording: str = Header(...),
    x_uploaded: str | None = Header(default=None),
    x_taken: float | None = Header(default=None),
) -> dict:
    """Give a link to put a stretch of the glasses' sound in R2, or file one put there by when it started."""
    if not UPLOAD_ID_PATTERN.match(x_recording):
        raise HTTPException(422, "X-Recording must be letters, digits and dashes")

    if x_uploaded is None:
        return glasses.upload_slot(x_recording)

    if not glasses.UPLOAD_NAME_PATTERN.match(x_uploaded) or x_taken is None:
        raise HTTPException(422, "X-Uploaded must name an upload link this server gave out, with X-Taken")

    path = glasses.accept_uploaded_sound(x_recording, x_uploaded, x_taken)

    if path is None:
        raise HTTPException(404, "that sound isn't in storage, or is over 5 MB")

    return {"sound": path.name}


class Photo(BaseModel):
    photo: str


@router.post("/glasses/look")
def look(body: Photo, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Look at a photo that just arrived and say what, if anything, the glasses should show for the goals."""
    if not PHOTO_PATTERN.match(body.photo):
        raise HTTPException(422, "photo must be a name this server gave out")

    return {"nudge": live.nudge_for_photo(conn, glasses.GLASSES_DIR / body.photo)}


@router.websocket("/glasses/listen")
async def listen(socket: WebSocket) -> None:
    """Hear what is said near the glasses as it is said, and send back any nudge the goals call for."""
    await socket.accept()
    await live.listen(socket)


FIRMWARE_DIR = DATA_DIR / "firmware"


def latest_firmware() -> dict | None:
    """Return the newest published glasses firmware's details, read fresh from R2."""
    try:
        return json.loads(
            storage.bucket().Object(storage.bucket_key(FIRMWARE_DIR / "latest.json")).get()["Body"].read()
        )
    except Exception as error:
        if storage.is_not_found(error):
            return None
        raise


@router.post("/glasses/recordings/{recording}/end")
def end_glasses_upload(recording: str, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Say a glasses upload is over, which starts processing it."""
    if not UPLOAD_ID_PATTERN.match(recording):
        raise HTTPException(422, "the recording id must be letters, digits and dashes")

    ended = db.end_glasses_upload(conn, recording)
    conn.commit()

    return {"ended": ended, "started": jobs.process_ended_glasses_uploads() if ended else []}


@router.get("/glasses/firmware")
def glasses_firmware() -> dict:
    """Say which glasses firmware is newest, with a short-lived link to download it."""
    firmware = latest_firmware()

    if firmware is None:
        raise HTTPException(404, "no firmware published")

    firmware_path = FIRMWARE_DIR / pathlib.PurePosixPath(firmware["key"]).name
    url = storage.download_url(firmware_path, "application/octet-stream", seconds=3600)

    return {"version": firmware["version"], "size": firmware["size"], "crc32": firmware["crc32"], "url": url}


class PhonePoint(BaseModel):
    at: datetime
    lat: float = Field(ge=-90, le=90)
    lon: float = Field(ge=-180, le=180)
    accuracy_m: float | None = Field(None, ge=0)


class PhoneTrail(BaseModel):
    points: list[PhonePoint]


@router.post("/locations")
def phone_locations(body: PhoneTrail, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Keep where the phone was while the glasses were connected, so glasses uploads know where they were."""
    db.save_phone_locations(conn, [(point.at, point.lat, point.lon, point.accuracy_m) for point in body.points])
    conn.commit()

    return {"saved": len(body.points)}


@router.get("/glasses/status")
def glasses_status(conn: psycopg.Connection = Depends(connection)) -> dict:
    """Say whether the glasses are sending, how many photos the current glasses upload has, and what is processing."""
    latest = db.latest_glasses_upload(conn)
    rate = current_settings(conn).frames_per_minute
    expected_gap = 60 / rate if rate else None

    return {
        "sending": latest is not None
        and expected_gap is not None
        and latest["seconds_since_last"] < PHOTOS_MISSED_BEFORE_QUIET * expected_gap,
        "photos": latest["photos"] if latest else 0,
        "seconds_since_last": latest["seconds_since_last"] if latest else None,
        "processing": db.count_processing_jobs(conn),
    }
