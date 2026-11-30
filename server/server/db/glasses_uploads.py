"""Glasses uploads: the photos arriving for each, and when each ends."""

from datetime import datetime

import psycopg


def note_frame(conn: psycopg.Connection, upload: str, taken: datetime, arrived: datetime) -> tuple[str, datetime]:
    """Count a frame in the open part of a glasses upload, opening a new part if needed; return (name, start)."""
    row = conn.execute(
        "update glasses_upload set last_frame_at = %s, photos = photos + 1 where base = %s and job_id is null"
        " returning name, started_at",
        (arrived, upload),
    ).fetchone()

    if row is not None:
        return row

    (part_count,) = conn.execute("select count(*) from glasses_upload where base = %s", (upload,)).fetchone()
    name = upload if part_count == 0 else f"{upload}-part{part_count + 1}"

    return conn.execute(
        "insert into glasses_upload (name, base, part, started_at, last_frame_at, photos) values (%s, %s, %s, %s, %s, 1)"
        " on conflict (name) do update set last_frame_at = excluded.last_frame_at, photos = glasses_upload.photos + 1"
        " returning name, started_at",
        (name, upload, part_count + 1, taken, arrived),
    ).fetchone()


def end_glasses_upload(conn: psycopg.Connection, upload: str) -> list[str]:
    """Mark a glasses upload's open part as over, and return its name if there was one."""
    rows = conn.execute(
        "update glasses_upload set ended_at = now() where base = %s and job_id is null and ended_at is null returning name",
        (upload,),
    )

    return [name for (name,) in rows]


def ended_glasses_uploads(conn: psycopg.Connection) -> list[str]:
    """Return the glasses uploads that were ended and aren't being processed yet."""
    rows = conn.execute(
        "select name from glasses_upload where job_id is null and photos > 0 and ended_at is not null order by started_at"
    )

    return [name for (name,) in rows]


def close_glasses_upload(conn: psycopg.Connection, name: str, job_id) -> None:
    """Tie a glasses upload to the job that processes it, so later frames start a new part."""
    conn.execute(
        "update glasses_upload set ended_at = coalesce(ended_at, now()),"
        " job_id = coalesce(%s, (select id from job where task ->> 'glasses_upload' = %s)) where name = %s",
        (job_id, name, name),
    )


def glasses_upload_start(conn: psycopg.Connection, name: str) -> datetime | None:
    """Return when a glasses upload's first frame was taken."""
    row = conn.execute("select started_at from glasses_upload where name = %s", (name,)).fetchone()

    return row[0] if row else None


def latest_glasses_upload(conn: psycopg.Connection) -> dict | None:
    """Return how many photos the newest open glasses upload has and how long ago the last one arrived."""
    row = conn.execute(
        "select photos, extract(epoch from now() - last_frame_at) from glasses_upload"
        " where job_id is null and ended_at is null order by last_frame_at desc limit 1"
    ).fetchone()

    return {"photos": row[0], "seconds_since_last": round(float(row[1]), 1)} if row else None


def end_older_glasses_uploads(conn: psycopg.Connection, upload: str) -> list[str]:
    """Mark as over every open glasses upload that started before this one's open part, and return their names."""
    rows = conn.execute(
        "update glasses_upload set ended_at = now() where job_id is null and ended_at is null and base <> %(base)s"
        " and started_at < (select max(started_at) from glasses_upload where base = %(base)s and job_id is null)"
        " returning name",
        {"base": upload},
    )

    return [name for (name,) in rows]
