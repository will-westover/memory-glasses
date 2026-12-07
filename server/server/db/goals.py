"""Goals in the wearer's own words, and the moments in recordings where each one mattered."""

import psycopg


def goals(conn: psycopg.Connection, goal_ids: list[int] | None = None) -> list[dict]:
    """Return every goal, or the given ones, newest first, with how often each was kept and missed."""
    rows = conn.execute(
        "select g.id, g.text, g.active, g.created_at, g.checked_at,"
        "       count(m.id) filter (where m.kept), count(m.id) filter (where not m.kept), count(m.id),"
        "       max(m.start_at)"
        "  from goal g left join goal_moment m on m.goal_id = g.id"
        " where %(ids)s::bigint[] is null or g.id = any(%(ids)s::bigint[])"
        " group by g.id order by g.created_at desc, g.id desc",
        {"ids": goal_ids},
    )

    return [
        {
            "id": goal_id,
            "text": text,
            "on": active,
            "created_at": created_at,
            "checked_at": checked_at,
            "kept": kept,
            "missed": missed,
            "moments": moments,
            "last_at": last_at,
        }
        for goal_id, text, active, created_at, checked_at, kept, missed, moments, last_at in rows
    ]


def add_goal(conn: psycopg.Connection, text: str) -> int:
    """Store a new goal and return its id."""
    return conn.execute("insert into goal (text) values (%s) returning id", (text,)).fetchone()[0]


def change_goal(conn: psycopg.Connection, goal_id: int, text: str) -> bool:
    """Reword a goal and forget its moments, which are found again; return whether it exists."""
    changed = conn.execute(
        "update goal set text = %s, checked_at = null where id = %s returning id", (text, goal_id)
    ).fetchone()
    conn.execute("delete from goal_moment where goal_id = %s", (goal_id,))

    return changed is not None


def turn_goal(conn: psycopg.Connection, goal_id: int, on: bool) -> bool:
    """Turn a goal on or off; return whether it exists."""
    turned = conn.execute("update goal set active = %s where id = %s returning id", (on, goal_id)).fetchone()

    return turned is not None


def delete_goal(conn: psycopg.Connection, goal_id: int) -> bool:
    """Delete a goal and its moments; return whether it existed."""
    return conn.execute("delete from goal where id = %s returning id", (goal_id,)).fetchone() is not None


def mark_goals_checked(conn: psycopg.Connection, goal_ids: list[int]) -> None:
    conn.execute("update goal set checked_at = now() where id = any(%s)", (goal_ids,))


def save_goal_moments(conn: psycopg.Connection, recording_id: str, goal_ids: list[int], moments: list[dict]) -> None:
    """Replace the given goals' moments in one recording, each shown with the photo taken nearest its start."""
    conn.execute("delete from goal_moment where recording_id = %s and goal_id = any(%s)", (recording_id, goal_ids))

    for moment in moments:
        conn.execute(
            "insert into goal_moment (goal_id, recording_id, frame_id, start_at, end_at, kept, note)"
            " values (%(goal)s, %(recording)s,"
            "         (select id from frame where recording_id = %(recording)s"
            "           order by abs(extract(epoch from captured_at - %(start)s)) limit 1),"
            "         %(start)s, %(end)s, %(kept)s, %(note)s)",
            {"recording": recording_id, **moment},
        )


def goal_moments(conn: psycopg.Connection, goal_id: int) -> list[dict]:
    """Return a goal's moments, newest first, each with its recording, photo and seconds into the recording."""
    rows = conn.execute(
        "select m.id, m.recording_id, r.started_at, extract(epoch from m.start_at - r.started_at), m.start_at,"
        "       m.end_at, m.kept, m.note, f.image_path"
        "  from goal_moment m join recording r on r.id = m.recording_id left join frame f on f.id = m.frame_id"
        " where m.goal_id = %s order by m.start_at desc",
        (goal_id,),
    )

    return [
        {
            "id": moment_id,
            "recording_id": recording_id,
            "recording_started_at": started_at,
            "offset_seconds": float(offset),
            "start": start,
            "end": end,
            "kept": kept,
            "note": note,
            "image_path": image_path,
        }
        for moment_id, recording_id, started_at, offset, start, end, kept, note, image_path in rows
    ]


def scene_things(conn: psycopg.Connection, recording_id: str) -> dict[int, list[str]]:
    """Return the names of the objects seen in each of a recording's scenes, by scene id."""
    rows = conn.execute(
        "select s.event_id, array_agg(distinct coalesce(s.name, t.name))"
        "  from sighting s join thing t on t.id = s.thing_id join event e on e.id = s.event_id"
        " where e.recording_id = %s and t.kind <> 'person' and coalesce(s.name, t.name) is not null"
        " group by s.event_id",
        (recording_id,),
    )

    return dict(rows.fetchall())


def recordings_oldest_first(conn: psycopg.Connection) -> list[str]:
    return [row[0] for row in conn.execute("select id from recording order by started_at")]


def save_live_photo(conn: psycopg.Connection, image_path: str, summary: str, things: list[str]) -> None:
    """Keep what one photo showed while it is recent, and forget photos older than a day."""
    conn.execute("delete from live_photo where taken_at < now() - interval '1 day'")
    conn.execute(
        "insert into live_photo (image_path, summary, things) values (%s, %s, %s) on conflict (image_path) do nothing",
        (image_path, summary, things),
    )


def recent_live_photos(conn: psycopg.Connection, seconds: float) -> list[dict]:
    """Return what the photos of the last few seconds showed, oldest first."""
    rows = conn.execute(
        "select taken_at, summary, things from live_photo where taken_at > now() - make_interval(secs => %s)"
        " order by taken_at",
        (seconds,),
    )

    return [{"at": at, "summary": summary, "things": things} for at, summary, things in rows]


def save_live_speech(conn: psycopg.Connection, text: str) -> None:
    """Keep what was just said while it is recent, and forget speech older than a day."""
    conn.execute("delete from live_speech where said_at < now() - interval '1 day'")
    conn.execute("insert into live_speech (text) values (%s)", (text,))


def recent_live_speech(conn: psycopg.Connection, seconds: float) -> list[dict]:
    """Return what was said in the last few seconds, oldest first."""
    rows = conn.execute(
        "select said_at, text from live_speech where said_at > now() - make_interval(secs => %s) order by said_at",
        (seconds,),
    )

    return [{"at": at, "text": text} for at, text in rows]


def goals_ready_to_nudge(conn: psycopg.Connection, cooldown_seconds: float) -> list[dict]:
    """Return the goals not nudged in the last few seconds."""
    rows = conn.execute(
        "select g.id, g.text from goal g"
        " where g.active and not exists (select 1 from nudge n where n.goal_id = g.id"
        "                    and n.at > now() - make_interval(secs => %s))"
        " order by g.created_at",
        (cooldown_seconds,),
    )

    return [{"id": goal_id, "text": text} for goal_id, text in rows]


def save_nudge(conn: psycopg.Connection, goal_id: int, lines: list[str]) -> None:
    conn.execute("insert into nudge (goal_id, lines) values (%s, %s)", (goal_id, lines))
