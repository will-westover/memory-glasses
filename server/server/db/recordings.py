"""Recordings, their frames, captions and transcripts."""

import json
from pathlib import Path

import psycopg

from server.db.people import remove_faceless_people


def frame_position(frame: dict) -> tuple:
    """Return a manifest frame's (x, y, z, yaw, camera), or Nones if the recording had no positions. The camera is the
    phone's full view when it saved one: its 4x4 transform (column by column), fx, fy, cx, cy, and image width and
    height."""
    pose, camera = frame.get("position"), frame.get("camera")

    if not pose:
        return (None, None, None, None, None)

    return (*[float(value) for value in pose[:4]], [float(value) for value in camera] if camera else None)


def recording_files(manifest: dict) -> dict:
    """Return what a manifest says was kept with a recording: its video, frame rate and extra files."""
    return {
        "video": manifest.get("video_file"),
        "rate": manifest.get("frames_per_minute"),
        "extras": manifest.get("extras", []),
    }


def save_recording_files(conn: psycopg.Connection, recording_id: str, manifest: dict) -> None:
    """Store what a manifest says was kept with a recording."""
    conn.execute(
        "update recording set video_file = %(video)s, frames_per_minute = %(rate)s, extras = %(extras)s where id = %(id)s",
        {"id": recording_id, **recording_files(manifest)},
    )


def kept_files(conn: psycopg.Connection, recording_id: str) -> dict:
    """Return whether a recording kept its video and a lidar mesh, and its frame rate."""
    video, rate, extras = conn.execute(
        "select video_file, frames_per_minute, extras from recording where id = %s", (recording_id,)
    ).fetchone()

    return {"has_video": video is not None, "frames_per_minute": rate, "has_mesh": "mesh.obj" in extras}


def save_recording(conn: psycopg.Connection, recording_dir: Path) -> dict:
    """Store a recording folder's manifest, keeping the captions of frames that are unchanged."""
    manifest = json.loads((recording_dir / "manifest.json").read_text())
    recording_id = manifest["id"]
    folder = f"moments/{recording_id}"

    manifest_frames = {(f"{folder}/{frame['file']}", frame["fingerprint"]): frame for frame in manifest["frames"]}

    with conn.transaction():
        conn.execute(
            "insert into recording (id, source, started_at, duration_seconds, audio_path, video_file, frames_per_minute, extras)"
            " values (%(id)s, %(source)s, %(started_at)s, %(duration)s, %(audio)s, %(video)s, %(rate)s, %(extras)s)"
            " on conflict (id) do update set source = excluded.source, started_at = excluded.started_at,"
            " duration_seconds = excluded.duration_seconds, audio_path = excluded.audio_path,"
            " video_file = excluded.video_file, frames_per_minute = excluded.frames_per_minute, extras = excluded.extras",
            {
                "id": recording_id,
                "source": manifest["source"],
                "started_at": manifest["started_at"],
                "duration": manifest["duration_seconds"],
                "audio": f"{folder}/{manifest['audio']}" if manifest["audio"] else None,
                **recording_files(manifest),
            },
        )

        conn.execute("delete from location where recording_id = %s", (recording_id,))

        if manifest.get("lat") is not None and manifest.get("lon") is not None:
            conn.execute(
                "insert into location (recording_id, at, lat, lon) values (%s, %s, %s, %s)",
                (recording_id, manifest["started_at"], manifest["lat"], manifest["lon"]),
            )

        stored_frames = {
            (image_path, fingerprint): (frame_id, captioned)
            for frame_id, image_path, fingerprint, captioned in conn.execute(
                "select id, image_path, fingerprint, captioned_at is not null from frame where recording_id = %s",
                (recording_id,),
            )
        }

        removed_frames = [stored_frames[key] for key in stored_frames.keys() - manifest_frames.keys()]
        conn.execute("delete from frame where id = any(%s)", ([frame_id for frame_id, _ in removed_frames],))

        with conn.cursor() as cursor:
            cursor.executemany(
                "update frame set captured_at = %s, x = %s, y = %s, z = %s, yaw = %s, camera = %s where id = %s",
                [
                    (manifest_frames[key]["captured_at"], *frame_position(manifest_frames[key]), stored_frames[key][0])
                    for key in manifest_frames.keys() & stored_frames.keys()
                ],
            )

            cursor.executemany(
                "insert into frame (recording_id, captured_at, image_path, fingerprint, x, y, z, yaw, camera)"
                " values (%s, %s, %s, %s, %s, %s, %s, %s, %s)",
                [
                    (recording_id, manifest_frames[key]["captured_at"], *key, *frame_position(manifest_frames[key]))
                    for key in manifest_frames.keys() - stored_frames.keys()
                ],
            )

    return {
        "frames": len(manifest_frames),
        "captions_kept": sum(stored_frames[key][1] for key in manifest_frames.keys() & stored_frames.keys()),
        "captions_lost": sum(captioned for _, captioned in removed_frames),
        "changed": bool(stored_frames) and manifest_frames.keys() != stored_frames.keys(),
    }


FIRST_LOCATION_JOIN = " left join lateral (select lat, lon from location where location.recording_id = s.id order by at limit 1) l on true"


FILED_PLACE = (
    "select p.name from visit g join place p on p.id = g.place_id where g.recording_id = s.id"
    " and p.name is not null order by g.start_at limit 1"
)


def list_recordings(conn: psycopg.Connection, before=None, limit: int | None = None) -> list[tuple]:
    """Return recordings newest first, those that started before a time if one is given, with where each started."""
    return conn.execute(
        "select s.id, s.source, s.started_at, s.duration_seconds,"
        "       (select count(*) from frame f where f.recording_id = s.id), s.audio_path is not null, l.lat, l.lon, s.title,"
        f"       ({FILED_PLACE})"
        f" from recording s{FIRST_LOCATION_JOIN}"
        " where %(before)s::timestamptz is null or s.started_at < %(before)s::timestamptz"
        " order by s.started_at desc limit %(limit)s",
        {"before": before, "limit": limit},
    ).fetchall()


def save_phone_locations(conn: psycopg.Connection, points: list[tuple]) -> None:
    """Store where the phone was, as (at, lat, lon, accuracy in metres), keeping any already stored."""
    with conn.cursor() as cursor:
        cursor.executemany(
            "insert into phone_location (at, lat, lon, accuracy_m) values (%s, %s, %s, %s) on conflict (at) do nothing",
            points,
        )


def locate_from_phone(conn: psycopg.Connection, recording_id: str) -> int:
    """Give a recording with no location of its own the phone's locations while it ran. Return how many it got."""
    return conn.execute(
        "insert into location (recording_id, at, lat, lon, accuracy_m)"
        " select m.id, p.at, p.lat, p.lon, p.accuracy_m from recording m, phone_location p"
        "  where m.id = %(id)s and not exists (select 1 from location where recording_id = m.id)"
        "    and p.at between m.started_at and m.started_at + make_interval(secs => m.duration_seconds)",
        {"id": recording_id},
    ).rowcount


def recording_list(conn: psycopg.Connection, recordings: list[str] | None = None) -> list[dict]:
    """Return every recording, or only the named ones, newest first, with title, start, length, where it started and
    the place it is filed at."""
    rows = conn.execute(
        f"select s.id, s.title, s.started_at, s.duration_seconds, l.lat, l.lon, ({FILED_PLACE})"
        f" from recording s{FIRST_LOCATION_JOIN}"
        " where %(recordings)s::text[] is null or s.id = any(%(recordings)s::text[]) order by s.started_at desc",
        {"recordings": recordings},
    )

    return [
        {"id": recording_id, "title": title, "start": start, "seconds": seconds, "lat": lat, "lon": lon, "filed": filed}
        for recording_id, title, start, seconds, lat, lon, filed in rows
    ]


def recording_start_and_location(conn: psycopg.Connection, recording_id: str) -> tuple:
    """Return (started_at, lat, lon) for a recording, with where it started if known."""
    return conn.execute(
        f"select s.started_at, l.lat, l.lon from recording s{FIRST_LOCATION_JOIN} where s.id = %s", (recording_id,)
    ).fetchone()


def frames_without_caption(conn: psycopg.Connection, recording_id: str, limit: int | None = None) -> list[tuple]:
    """Return (frame id, image path, seconds into the recording) for frames with no caption."""
    return conn.execute(
        "select f.id, f.image_path, extract(epoch from f.captured_at - m.started_at) from frame f"
        " join recording m on m.id = f.recording_id where f.recording_id = %s and f.captioned_at is null"
        " order by f.captured_at limit %s",
        (recording_id, limit),
    ).fetchall()


def clean_box(box: list[float]) -> list[float] | None:
    """Return a box of four fractions kept inside the picture, or None if it isn't one."""
    if len(box) != 4:
        return None

    left, top, width, height = (min(max(value, 0.0), 1.0) for value in box)

    return [left, top, min(width, 1 - left), min(height, 1 - top)]


def save_caption(conn: psycopg.Connection, frame_id: int, caption) -> None:
    """Store a frame's caption, replacing any earlier one."""
    conn.execute(
        "update frame set summary = %s, captioned_at = now() where id = %s",
        (caption.summary, frame_id),
    )

    conn.execute("delete from caption_object where frame_id = %s", (frame_id,))
    conn.execute("delete from caption_text where frame_id = %s", (frame_id,))

    with conn.cursor() as cursor:
        cursor.executemany(
            "insert into caption_object (frame_id, name, location, details, box) values (%s, %s, %s, %s, %s)",
            [(frame_id, item.name, item.location, item.details, clean_box(item.box)) for item in caption.objects],
        )

        cursor.executemany(
            "insert into caption_text (frame_id, text, surface) values (%s, %s, %s)",
            [(frame_id, item.text, item.surface) for item in caption.texts],
        )


def clear_captions(conn: psycopg.Connection, recording_id: str) -> None:
    """Mark every frame of a recording as not captioned."""
    conn.execute("update frame set captioned_at = null where recording_id = %s", (recording_id,))


def captioned_frames(conn: psycopg.Connection, recording_id: str) -> list[dict]:
    """Return every captioned frame of a recording, oldest first."""
    rows = conn.execute(
        "select f.id, f.image_path, f.captured_at, extract(epoch from f.captured_at - s.started_at),"
        "       case when f.x is null then null else json_build_array(f.x, f.y, f.z, f.yaw) end,"
        "       f.summary, r.name,"
        "       (select coalesce(json_agg(json_build_object('name', o.name, 'location', o.location,"
        "          'details', o.details, 'box', o.box)), '[]')"
        "          from caption_object o where o.frame_id = f.id),"
        "       (select coalesce(json_agg(json_build_array(t.text, t.surface)), '[]')"
        "          from caption_text t where t.frame_id = f.id)"
        "       ,(select coalesce(json_agg(distinct jsonb_build_object('id', p.id, 'name', p.name, 'face_id',"
        "          (select f2.id from face f2 join thing t2 on t2.id = f2.thing_id"
        "            where coalesce(t2.merged_into, t2.id) = p.id order by f2.w * f2.h * f2.score desc limit 1))), '[]')"
        "          from face fc join thing t on t.id = fc.thing_id join thing p on p.id = coalesce(t.merged_into, t.id)"
        "         where fc.frame_id = f.id)"
        "  from frame f join recording s on s.id = f.recording_id left join room r on r.id = f.room_id"
        " where f.recording_id = %s and f.captioned_at is not null"
        " order by f.captured_at",
        (recording_id,),
    ).fetchall()

    return [
        {
            "id": frame_id,
            "image_path": image_path,
            "at": captured_at,
            "offset_seconds": float(offset),
            "summary": summary,
            "objects": objects,
            "texts": [tuple(item) for item in texts],
            "people": people,
            "position": pose,
            "room": room,
        }
        for frame_id, image_path, captured_at, offset, pose, summary, room, objects, texts, people in rows
    ]


def save_transcript(conn: psycopg.Connection, recording_id: str, lines) -> None:
    """Store a recording's transcript lines, each with its voiceprint, replacing any earlier ones."""
    conn.execute("delete from speech_line where recording_id = %s", (recording_id,))

    with conn.cursor() as cursor:
        cursor.executemany(
            "insert into speech_line (recording_id, start_at, end_at, offset_seconds, speaker, text, voice)"
            " select id, started_at + make_interval(secs => %s), started_at + make_interval(secs => %s), %s, %s, %s, %s"
            " from recording where id = %s",
            [
                (
                    line.start,
                    line.end,
                    line.start,
                    line.speaker,
                    line.text.strip(),
                    "[" + ",".join(f"{value:.6f}" for value in line.voice) + "]" if line.voice is not None else None,
                    recording_id,
                )
                for line in lines
                if line.text.strip()
            ],
        )


def transcript(conn: psycopg.Connection, recording_id: str) -> list[tuple]:
    """Return the transcript as (offset seconds, speaker, text)."""
    return conn.execute(
        "select offset_seconds, speaker, text from speech_line where recording_id = %s order by start_at",
        (recording_id,),
    ).fetchall()


def transcript_lines(conn: psycopg.Connection, recording_id: str) -> list[dict]:
    """Return the transcript lines with start and end offsets, each spoken by a named person when the voice is known."""
    rows = conn.execute(
        "select a.id, a.start_at, a.offset_seconds, a.offset_seconds + extract(epoch from a.end_at - a.start_at),"
        "       coalesce(p.name, a.speaker), a.text, p.id"
        "  from speech_line a left join thing t on t.id = a.thing_id"
        "  left join thing p on p.id = coalesce(t.merged_into, t.id)"
        " where a.recording_id = %s order by a.start_at",
        (recording_id,),
    ).fetchall()

    return [
        {
            "id": line_id,
            "at": start_at,
            "start": float(start),
            "end": float(end),
            "speaker": speaker,
            "text": text,
            "person_id": person_id,
        }
        for line_id, start_at, start, end, speaker, text, person_id in rows
    ]


def covers(conn: psycopg.Connection, recording_ids: list[str] | None = None) -> dict[str, str]:
    """Return the first frame's image path for each recording, or for the given ones."""
    rows = conn.execute(
        "select m.id, (select f.image_path from frame f where f.recording_id = m.id order by f.captured_at limit 1)"
        " from recording m where %(ids)s::text[] is null or m.id = any(%(ids)s::text[])",
        {"ids": recording_ids},
    )

    return {recording_id: path for recording_id, path in rows if path}


def counts(conn: psycopg.Connection) -> dict:
    """Return how many recordings, frames and facts are stored."""
    recordings, frames, facts = conn.execute(
        "select (select count(*) from recording), (select count(*) from frame), (select count(*) from fact)"
    ).fetchone()

    return {"moments": recordings, "frames": frames, "facts": facts}


def latest_recording_id(conn: psycopg.Connection) -> str | None:
    """Return the id of the newest recording."""
    row = conn.execute("select id from recording order by started_at desc limit 1").fetchone()

    return row[0] if row else None


def recording_ids_oldest_first(conn: psycopg.Connection) -> list[str]:
    """Return every recording's id in the order they were recorded."""
    return [row[0] for row in conn.execute("select id from recording order by started_at")]


def delete_recording(conn: psycopg.Connection, recording_id: str) -> list[str]:
    """Delete a recording, its jobs and glasses uploads, and unnamed people left with no faces; return the glasses uploads."""
    glasses_uploads = [
        name
        for (name,) in conn.execute(
            "select upload.name from glasses_upload upload join job j on j.id = upload.job_id where j.recording_id = %s",
            (recording_id,),
        )
    ]

    conn.execute("delete from glasses_upload where name = any(%s)", (glasses_uploads,))
    conn.execute("delete from job where recording_id = %s", (recording_id,))
    conn.execute("delete from recording where id = %s", (recording_id,))
    remove_faceless_people(conn)

    return glasses_uploads
