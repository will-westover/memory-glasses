"""Places, the rooms inside them, and the world map."""

import math
from datetime import datetime

import psycopg
from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import Response

from server import db
from server.ingest.facts import project_recordings
from server.ingest import places
from server.shared import storage
from server.shared.config import DATA_DIR
from server.ingest.poses import load_poses, thin
from server.shared.files import MOMENTS_DIR
from server.api.shared import NewName, connection, frame_json, image_url, redirect_to_stored

router = APIRouter()


SPOT_METRES = 0.25
SPOT_TURNS = 8


@router.get("/places")
def list_places(
    lat: float | None = None, lon: float | None = None, conn: psycopg.Connection = Depends(connection)
) -> list[dict]:
    """List places near a location (or all of them), most recently updated first."""
    return places.places_near(conn, lat, lon)


@router.get("/world")
def world(
    before: datetime | None = None,
    limit: int | None = Query(None, ge=1, le=500),
    conn: psycopg.Connection = Depends(connection),
) -> dict:
    """Return every place and the recordings with a location: all of them, or with `limit` a page of those at no place."""
    located = db.located_recordings(conn, unplaced=limit is not None, before=before, limit=limit)
    covers = db.covers(conn, [recording["id"] for recording in located])

    return {
        "places": [place for place in db.list_places(conn) if place["lat"] is not None],
        "moments": [{**recording, "cover": image_url(covers.get(recording["id"]))} for recording in located],
    }


def one_per_spot(recordings: list[dict]) -> list[dict]:
    """Keep the first photo taken from each spot facing each way, so a busy place draws one marker per view."""
    seen = set()
    kept = []

    for recording in recordings:
        frames = []

        for frame in recording["frames"]:
            pose = frame["position"]

            if pose is None:
                continue

            turn = round(pose["yaw"] / (2 * math.pi / SPOT_TURNS)) % SPOT_TURNS
            spot = (round(pose["x"] / SPOT_METRES), round(pose["z"] / SPOT_METRES), turn)

            if spot not in seen:
                seen.add(spot)
                frames.append(frame)

        kept.append({**recording, "frames": frames})

    return kept


@router.get("/places/{place_id}")
def place_detail(place_id: int, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Return a place's rooms and the recordings recorded there."""
    found = next((place for place in db.list_places(conn) if place["id"] == place_id), None)

    if found is None:
        raise HTTPException(404, "no such place")

    return {**found, "rooms": db.place_rooms(conn, place_id), "moment_ids": db.place_recordings(conn, place_id)}


@router.get("/places/{place_id}/scene")
def place_scene(place_id: int, spread: bool = False, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Return every recording that shares a place's map, with its path and frames (newest per view with `spread`)."""
    recordings = []
    mesh_recording = None

    for recording_id in db.place_recordings(conn, place_id):
        poses_file = MOMENTS_DIR / recording_id / "poses.json"

        if not (db.recording_place(conn, recording_id) or {}).get("in_map"):
            continue

        started_at, _, _ = db.recording_start_and_location(conn, recording_id)
        recordings.append(
            {
                "id": recording_id,
                "started_at": started_at,
                "path": thin(load_poses(poses_file), 300) if storage.local_copy(poses_file) else [],
                "frames": [frame_json(frame) for frame in db.captioned_frames(conn, recording_id)],
            }
        )

        if mesh_recording is None and storage.exists(MOMENTS_DIR / recording_id / "mesh.obj"):
            mesh_recording = recording_id

    return {
        "id": place_id,
        "mesh_moment": mesh_recording,
        "moments": one_per_spot(recordings) if spread else recordings,
    }


@router.get("/places/{place_id}/map")
def place_map_file(place_id: int, conn: psycopg.Connection = Depends(connection)) -> Response:
    """Return a place's saved ARKit map, so the phone can recognise it."""
    path = db.place_map(conn, place_id)
    file = (DATA_DIR / path).resolve() if path else None

    if file is None:
        raise HTTPException(404, "no map for this place")

    return redirect_to_stored(file, "application/octet-stream")


@router.put("/places/{place_id}")
def rename_place(place_id: int, body: NewName, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Name or rename a place."""
    name = body.name.strip() if body.name and body.name.strip() else None
    old = db.place_name(conn, place_id)

    if not db.name_place(conn, place_id, name, by_user=True):
        raise HTTPException(404, "no such place")

    conn.commit()

    if old != name:
        project_recordings(conn, db.place_recordings(conn, place_id))

    return {"id": place_id, "name": name}


@router.put("/rooms/{room_id}")
def rename_room(room_id: int, body: NewName, conn: psycopg.Connection = Depends(connection)) -> dict:
    """Rename a room, and write the facts of the recordings with photos taken in it again."""
    name = body.name.strip() if body.name and body.name.strip() else None

    if name is None:
        raise HTTPException(422, "a room needs a name")

    old = db.room_name(conn, room_id)
    place_id = db.name_room(conn, room_id, name)

    if place_id is None:
        raise HTTPException(404, "no such room")

    conn.commit()

    if old != name:
        project_recordings(conn, db.room_recordings(conn, room_id))

    return {"id": room_id, "name": name}
