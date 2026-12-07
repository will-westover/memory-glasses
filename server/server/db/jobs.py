"""Jobs: slow work done away from requests."""

import psycopg
from psycopg.types.json import Jsonb


def new_job(conn: psycopg.Connection, frames_per_minute: float, task: dict | None = None, status: str = "processing"):
    """Record a new processing job and what it should do, and return its id, or None if that glasses upload has one."""
    row = conn.execute(
        "insert into job (frames_per_minute, task, status) values (%s, %s, %s)"
        " on conflict ((task ->> 'glasses_upload')) where task ->> 'glasses_upload' is not null do nothing returning id",
        (frames_per_minute, Jsonb(task) if task else None, status),
    ).fetchone()

    return row[0] if row else None


def job_task(conn: psycopg.Connection, job_id) -> dict | None:
    """Return what a job should do."""
    row = conn.execute("select task from job where id = %s", (job_id,)).fetchone()

    return row[0] if row else None


def job_status(conn: psycopg.Connection, job_id) -> str | None:
    """Return a job's status, or None if there is no such job."""
    row = conn.execute("select status from job where id = %s", (job_id,)).fetchone()

    return row[0] if row else None


def update_job(conn: psycopg.Connection, job_id, **fields) -> None:
    """Change a job's status, step, recording or error."""
    names = ", ".join(f"{name} = %({name})s" for name in fields)
    conn.execute(f"update job set {names} where id = %(id)s", {**fields, "id": job_id})


def recent_jobs(conn: psycopg.Connection, limit: int = 20) -> list[dict]:
    """Return the most recent jobs, newest first."""
    rows = conn.execute(
        "select id, received_at, status, step, recording_id, error from job"
        " where coalesce(task ->> 'kind', '') not in ('facts', 'goals') order by received_at desc limit %s",
        (limit,),
    )

    return [
        {
            "id": job_id,
            "received_at": received_at,
            "status": status,
            "step": step,
            "moment_id": recording_id,
            "error": error,
        }
        for job_id, received_at, status, step, recording_id, error in rows
    ]


def count_processing_jobs(conn: psycopg.Connection) -> int:
    """Return how many jobs are being worked on."""
    return conn.execute("select count(*) from job where status = 'processing'").fetchone()[0]


def retry_job(conn: psycopg.Connection, job_id) -> bool:
    """Set a failed job back to processing, and say whether there was one."""
    row = conn.execute(
        "update job set status = 'processing', step = null, error = null"
        " where id = %s and status = 'failed' and task is not null returning id",
        (job_id,),
    ).fetchone()

    return row is not None
