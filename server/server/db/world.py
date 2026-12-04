"""The things and people seen, each sighting of them, and the events (recording, scenes, activities, conversations, days)."""

import psycopg


def lock_recording(conn: psycopg.Connection, recording_id: str) -> None:
    """Make another rebuild of this recording's facts wait until this transaction ends."""
    conn.execute("select pg_advisory_xact_lock(hashtext('facts:' || %s))", (recording_id,))


def forget_world(conn: psycopg.Connection, recording_id: str) -> None:
    """Delete a recording's events but its root, its sightings, and the things it saw that are no longer seen anywhere."""
    seen = [
        thing_id
        for (thing_id,) in conn.execute(
            "delete from sighting where frame_id in (select id from frame where recording_id = %s) returning thing_id",
            (recording_id,),
        )
    ]
    conn.execute("delete from event where recording_id = %s and level <> 'recording'", (recording_id,))
    conn.execute(
        "delete from thing e where e.id = any(%s) and e.kind <> 'person'"
        " and not exists (select 1 from sighting s where s.thing_id = e.id)",
        (list(set(seen)),),
    )


def save_scene(conn: psycopg.Connection, recording_id: str, start, end, title: str | None, summary: str | None) -> int:
    """Store one scene under its recording's event, if it has one, and return its id."""
    return conn.execute(
        "insert into event (recording_id, level, parent_id, start_at, end_at, title, summary)"
        " values (%(id)s, 'scene', (select id from event where recording_id = %(id)s and level = 'recording'),"
        " %(start)s, %(end)s, %(title)s, %(summary)s) returning id",
        {"id": recording_id, "start": start, "end": end, "title": title, "summary": summary},
    ).fetchone()[0]


def save_passage(conn: psycopg.Connection, recording_id: str, scene_id: int, start, end, said: str) -> None:
    """Store what was said in one passage of a scene."""
    conn.execute(
        "insert into event (recording_id, level, parent_id, start_at, end_at, summary)"
        " values (%s, 'passage', %s, %s, %s, %s)",
        (recording_id, scene_id, start, end, said),
    )


def renarrate_scene(conn: psycopg.Connection, scene_id: int, title: str, summary: str) -> None:
    """Replace a scene's title and summary and drop its passages, so what was said can be stored again."""
    conn.execute("update event set title = %s, summary = %s where id = %s", (title, summary, scene_id))
    conn.execute("delete from event where parent_id = %s and level = 'passage'", (scene_id,))


def new_thing(conn: psycopg.Connection, name: str, details: str | None, frame_id: int, box: list | None) -> int:
    """Store a newly seen thing, with the photo and box that show it best, and return its id."""
    return conn.execute(
        "insert into thing (kind, name, details, crop_frame_id, crop_box) values ('object', %s, %s, %s, %s) returning id",
        (name, details or None, frame_id, box),
    ).fetchone()[0]


def save_sightings(conn: psycopg.Connection, rows: list[tuple]) -> None:
    """Store sightings as (thing, frame, scene, at, where, details, box, source, name), then update when each was seen."""
    with conn.cursor() as cursor:
        cursor.executemany(
            "insert into sighting (thing_id, frame_id, event_id, at, place, details, box, source, name)"
            " values (%s, %s, %s, %s, %s, %s, %s, %s, %s)",
            rows,
        )

    conn.execute(
        "update thing e set first_seen = s.first, last_seen = s.last"
        " from (select thing_id, min(at) as first, max(at) as last from sighting where thing_id = any(%(ids)s)"
        "       group by thing_id) s"
        " where s.thing_id = e.id",
        {"ids": list({row[0] for row in rows})},
    )


def save_thing_vectors(conn: psycopg.Connection, vectors: dict[int, str]) -> None:
    """Store the embedding of each thing's name and details."""
    with conn.cursor() as cursor:
        cursor.executemany(
            "update thing set embedding = %s::halfvec where id = %s",
            [(vector, thing_id) for thing_id, vector in vectors.items()],
        )


def recording_things(conn: psycopg.Connection, recording_id: str) -> list[dict]:
    """Return the things first recorded in a recording that have a photo crop, with that photo."""
    rows = conn.execute(
        "select distinct e.id, e.name, e.details, f.image_path, e.crop_box from thing e"
        " join frame f on f.id = e.crop_frame_id"
        " where e.kind = 'object' and e.merged_into is null and e.crop_box is not null and f.recording_id = %s",
        (recording_id,),
    )

    return [
        {"id": thing_id, "name": name, "details": details, "image_path": image_path, "box": box}
        for thing_id, name, details, image_path, box in rows
    ]


LINK_CANDIDATES_SQL = """
    select e.id, e.name, e.details, f.image_path, e.crop_box, 1 - (e.embedding <=> n.embedding) as similarity
      from thing n, thing e join frame f on f.id = e.crop_frame_id
     where n.id = %(id)s and e.id <> n.id and e.kind = 'object' and e.merged_into is null
       and e.embedding is not null and e.crop_box is not null and f.recording_id <> %(recording)s
       and (%(place)s::bigint is null or exists (select 1 from sighting s join frame_visit fs on fs.frame_id = s.frame_id
                                                where s.thing_id = e.id and fs.place_id = %(place)s))
     order by e.embedding <=> n.embedding
     limit %(limit)s
"""


def link_candidates(
    conn: psycopg.Connection, thing_id: int, recording_id: str, place_id: int | None, limit: int
) -> list[dict]:
    """Return the earlier things from other recordings whose name and details read most alike: only those seen at the same
    place when the place is known."""
    conn.execute("set local hnsw.iterative_scan = relaxed_order")
    rows = conn.execute(
        LINK_CANDIDATES_SQL, {"id": thing_id, "recording": recording_id, "place": place_id, "limit": limit}
    ).fetchall()

    return [
        {"id": other, "name": name, "details": details, "image_path": image_path, "box": box, "similarity": similarity}
        for other, name, details, image_path, box, similarity in sorted(rows, key=lambda row: -row[5])
    ]


def link_things(conn: psycopg.Connection, thing_id: int, same_as: int, reason: str) -> None:
    """Record that a thing is the same as an earlier one; the link can be undone, nothing is moved."""
    conn.execute("update thing set merged_into = %s, merge_reason = %s where id = %s", (same_as, reason, thing_id))
    conn.execute(
        "update thing set first_seen = least(first_seen, (select first_seen from thing where id = %(new)s)),"
        " last_seen = greatest(last_seen, (select last_seen from thing where id = %(new)s)) where id = %(root)s",
        {"new": thing_id, "root": same_as},
    )


SEEN_AGAIN_SQL = """
    with now as (
        select distinct on (e.id) e.id, e.name, coalesce(e.merged_into, e.id) as root, s.at, s.place, s.details,
               r.name as room, s.frame_id, extract(epoch from s.at - m.started_at) as offset_seconds
          from thing e join frame crop on crop.id = e.crop_frame_id
          join sighting s on s.thing_id = e.id join frame f on f.id = s.frame_id
          join recording m on m.id = f.recording_id left join room r on r.id = f.room_id
         where crop.recording_id = %s
           and (e.merged_into is not null or exists (select 1 from thing other where other.merged_into = e.id))
         order by e.id, s.at desc
    )
    select now.id, now.name, now.at, now.place, now.details, now.room, now.frame_id, now.offset_seconds,
           before.at, before.place, before.details, before.room
      from now cross join lateral (
        select s.at, s.place, s.details, r.name as room from sighting s join thing e on e.id = s.thing_id
          join frame f on f.id = s.frame_id left join room r on r.id = f.room_id
         where coalesce(e.merged_into, e.id) = now.root and e.id <> now.id and s.at < now.at
         order by s.at desc limit 1
      ) before
     order by now.at
"""


def later_recordings_seeing_again(conn: psycopg.Connection, recording_id: str) -> list[str]:
    """Return the later recordings that saw again something this recording saw, oldest first."""
    rows = conn.execute(
        "with groups as (select distinct coalesce(e.merged_into, e.id) as root from thing e"
        "                join sighting s on s.thing_id = e.id join frame f on f.id = s.frame_id where f.recording_id = %(id)s)"
        " select distinct m.id, m.started_at from thing e join groups g on coalesce(e.merged_into, e.id) = g.root"
        "   join sighting s on s.thing_id = e.id join frame f on f.id = s.frame_id join recording m on m.id = f.recording_id"
        "  where m.started_at > (select started_at from recording where id = %(id)s) order by m.started_at",
        {"id": recording_id},
    ).fetchall()

    return [later for later, _ in rows]


def seen_again(conn: psycopg.Connection, recording_id: str) -> list[tuple[dict, dict]]:
    """Return each thing in a recording that was seen before, as (how it is now, how it was the last time before)."""
    rows = conn.execute(SEEN_AGAIN_SQL, (recording_id,)).fetchall()

    return [
        (
            {
                "thing_id": thing_id,
                "name": name,
                "at": at,
                "where": where,
                "details": details,
                "room": room,
                "frame_id": frame_id,
                "offset_seconds": float(offset),
            },
            {"at": before_at, "where": before_where, "details": before_details, "room": before_room},
        )
        for (
            thing_id,
            name,
            at,
            where,
            details,
            room,
            frame_id,
            offset,
            before_at,
            before_where,
            before_details,
            before_room,
        ) in rows
    ]


def save_changes(conn: psycopg.Connection, recording_id: str, changes: list[tuple[int, int, str]]) -> None:
    """Store what changed about things seen again in a recording, as (thing, frame, sentence), in place of earlier ones."""
    conn.execute(
        "update sighting set change = null where change is not null"
        " and frame_id in (select id from frame where recording_id = %s)",
        (recording_id,),
    )

    with conn.cursor() as cursor:
        cursor.executemany(
            "update sighting set change = %s where thing_id = %s and frame_id = %s",
            [(text, thing_id, frame_id) for thing_id, frame_id, text in changes],
        )


def recording_sightings(conn: psycopg.Connection, recording_id: str) -> list[dict]:
    """Return every sighting in a recording, in order, with what the thing was called there."""
    rows = conn.execute(
        "select s.thing_id, t.kind, coalesce(s.name, t.name), s.frame_id, s.event_id, s.at,"
        "       extract(epoch from s.at - r.started_at), s.place, s.details, s.source, s.change"
        "  from sighting s join thing t on t.id = s.thing_id join frame f on f.id = s.frame_id"
        "  join recording r on r.id = f.recording_id"
        " where f.recording_id = %s order by s.at, s.id",
        (recording_id,),
    )

    return [
        {
            "thing_id": thing_id,
            "kind": kind,
            "name": name,
            "frame_id": frame_id,
            "event_id": event_id,
            "at": at,
            "offset_seconds": float(offset),
            "where": where,
            "details": details,
            "source": source,
            "change": change,
        }
        for thing_id, kind, name, frame_id, event_id, at, offset, where, details, source, change in rows
    ]


def recording_events(conn: psycopg.Connection, recording_id: str) -> list[dict]:
    """Return a recording's events, in order."""
    rows = conn.execute(
        "select id, level, parent_id, start_at, end_at, title, summary from event where recording_id = %s"
        " order by start_at, id",
        (recording_id,),
    )

    return [
        {
            "id": event_id,
            "level": level,
            "parent_id": parent,
            "start": start,
            "end": end,
            "title": title,
            "summary": summary,
        }
        for event_id, level, parent, start, end, title, summary in rows
    ]


def last_seen(conn: psycopg.Connection, fact_id: int, recordings: list[str] | None = None) -> dict | None:
    """Return the latest sighting of the thing or person a fact is about, across its links: when, at which place and
    in which room, where and how it looked."""
    row = conn.execute(
        "select s.at, p.name, r.name, s.place, s.details, e.id from sighting s join thing e on e.id = s.thing_id"
        "  join frame f on f.id = s.frame_id left join room r on r.id = f.room_id"
        "  left join frame_visit fs on fs.frame_id = f.id left join place p on p.id = fs.place_id"
        " where coalesce(e.merged_into, e.id) = ("
        "       select coalesce(t.merged_into, t.id) from fact x join thing t on t.id = x.thing_id where x.id = %(id)s)"
        "   and (%(recordings)s::text[] is null or f.recording_id = any(%(recordings)s::text[]))"
        " order by s.at desc limit 1",
        {"id": fact_id, "recordings": recordings},
    ).fetchone()

    return dict(zip(("at", "place", "room", "where", "details", "thing_id"), row)) if row else None


def boxed_sightings_with_camera(conn: psycopg.Connection, recording_id: str) -> list[tuple]:
    """Return (sighting, camera view, box) for every boxed sighting in a recording whose photo has the camera's view."""
    return conn.execute(
        "select s.id, f.camera, s.box from sighting s join frame f on f.id = s.frame_id"
        " where f.recording_id = %s and f.camera is not null and s.box is not null",
        (recording_id,),
    ).fetchall()


def save_spots(conn: psycopg.Connection, spots: dict[int, list[float]]) -> None:
    """Store each sighting's spot, then give each thing the middle of its sightings' spots."""
    with conn.cursor() as cursor:
        cursor.executemany("update sighting set spot = %s where id = %s", [(xyz, sid) for sid, xyz in spots.items()])

    conn.execute(
        "update thing e set spot = array[m.x, m.y, m.z] from ("
        "  select thing_id, percentile_cont(0.5) within group (order by spot[1]) as x,"
        "         percentile_cont(0.5) within group (order by spot[2]) as y,"
        "         percentile_cont(0.5) within group (order by spot[3]) as z"
        "    from sighting where spot is not null and id = any(%s) group by thing_id) m"
        " where m.thing_id = e.id",
        (list(spots),),
    )


def spot_spread(conn: psycopg.Connection, recording_id: str) -> list[tuple]:
    """Return, for each thing with several spots in a recording, its name, how far its spots lie from its middle on
    average, and how many there are."""
    return conn.execute(
        "select e.name, avg(sqrt(power(s.spot[1] - e.spot[1], 2) + power(s.spot[2] - e.spot[2], 2)"
        "                        + power(s.spot[3] - e.spot[3], 2))), count(*)"
        "  from sighting s join thing e on e.id = s.thing_id join frame f on f.id = s.frame_id"
        " where f.recording_id = %s and s.spot is not null and e.spot is not null"
        " group by e.id, e.name having count(*) > 1 order by 2",
        (recording_id,),
    ).fetchall()


PLACED_THINGS = """
    select e.id, e.name, e.details, e.spot, e.merged_into, f.recording_id, fs.place_id, coalesce(fs.in_place_map, false)
           as in_map
      from thing e join frame f on f.id = e.crop_frame_id left join frame_visit fs on fs.frame_id = f.id
     where e.spot is not null
"""


def close_things(conn: psycopg.Connection, thing_id: int, metres: float, other_recordings: bool) -> list[dict]:
    """Return the things whose spot lies within `metres` of a thing's spot, nearest first: in the same recording, or in
    another recording mapped in the same place map. With other_recordings, only those from other recordings."""
    rows = conn.execute(
        f"with placed as ({PLACED_THINGS}), here as (select * from placed where id = %(id)s)"
        " select p.id, p.name, p.details,"
        "        sqrt(power(p.spot[1] - h.spot[1], 2) + power(p.spot[2] - h.spot[2], 2) + power(p.spot[3] - h.spot[3], 2))"
        "   from placed p, here h"
        "  where p.id <> h.id and p.merged_into is null and coalesce(h.merged_into, h.id) <> p.id"
        "    and (p.recording_id = h.recording_id and not %(other)s"
        "         or p.recording_id <> h.recording_id and p.place_id = h.place_id and p.in_map and h.in_map)"
        "    and sqrt(power(p.spot[1] - h.spot[1], 2) + power(p.spot[2] - h.spot[2], 2)"
        "             + power(p.spot[3] - h.spot[3], 2)) <= %(metres)s"
        "  order by 4",
        {"id": thing_id, "metres": metres, "other": other_recordings},
    ).fetchall()

    return [{"id": other, "name": name, "details": details, "metres": float(far)} for other, name, details, far in rows]


def fact_thing(conn: psycopg.Connection, fact_id: int) -> int | None:
    """Return the thing or person a fact is about, if any."""
    row = conn.execute("select thing_id from fact where id = %s", (fact_id,)).fetchone()

    return row[0] if row else None


def coverage(conn: psycopg.Connection, start, end, recordings: list[str] | None = None) -> list[dict]:
    """Return the recordings that overlap a time range, oldest first, each with its scenes, conversations and times."""
    rows = conn.execute(
        "select m.id, m.title, m.overview, m.started_at, m.started_at + make_interval(secs => m.duration_seconds),"
        "       coalesce((select json_agg(json_build_object('level', e.level, 'title', coalesce(e.title, e.summary),"
        "                 'start', e.start_at, 'end', e.end_at) order by e.start_at)"
        "                 from event e where e.recording_id = m.id and e.level in ('scene', 'conversation')), '[]')"
        "  from recording m"
        " where m.started_at <= %(end)s and m.started_at + make_interval(secs => m.duration_seconds) >= %(start)s"
        "   and (%(recordings)s::text[] is null or m.id = any(%(recordings)s::text[]))"
        " order by m.started_at",
        {"start": start, "end": end, "recordings": recordings},
    )

    return [
        {"id": recording_id, "title": title, "overview": overview, "start": began, "end": ended, "scenes": scenes}
        for recording_id, title, overview, began, ended, scenes in rows
    ]


def recording_scenes(conn: psycopg.Connection, recording_id: str) -> list[dict]:
    """Return a recording's scenes in order, each with its times, title, summary, people and frames."""
    rows = conn.execute(
        "select e.id, e.start_at, e.end_at, e.title, e.summary,"
        "       coalesce((select array_agg(distinct p.name) from sighting s join thing en on en.id = s.thing_id"
        "                  join thing p on p.id = coalesce(en.merged_into, en.id)"
        "                  where s.event_id = e.id and en.kind = 'person' and p.name is not null), '{}'),"
        "       coalesce((select array_agg(distinct s.frame_id) from sighting s where s.event_id = e.id), '{}')"
        "  from event e where e.recording_id = %s and e.level = 'scene' order by e.start_at",
        (recording_id,),
    )

    return [
        {
            "id": scene_id,
            "start": start,
            "end": end,
            "title": title,
            "summary": summary,
            "people": people,
            "frames": frames,
        }
        for scene_id, start, end, title, summary, people, frames in rows
    ]


def save_activity(
    conn: psycopg.Connection,
    recording_id: str,
    start,
    end,
    title: str,
    summary: str,
    highlight: str | None,
    scene_ids: list[int],
) -> int:
    """Store one activity of a recording, make its scenes part of it, and return its id."""
    activity_id = conn.execute(
        "insert into event (recording_id, level, parent_id, start_at, end_at, title, summary, highlight)"
        " values (%s, 'activity', %s, %s, %s, %s, %s, %s) returning id",
        (recording_id, recording_event(conn, recording_id), start, end, title, summary, highlight),
    ).fetchone()[0]
    conn.execute("update event set parent_id = %s where id = any(%s)", (activity_id, scene_ids))

    return activity_id


def recording_activities(conn: psycopg.Connection, recording_id: str) -> list[dict]:
    """Return a recording's activities in order, with where each starts and ends in it, in seconds."""
    rows = conn.execute(
        "select e.id, extract(epoch from e.start_at - r.started_at), extract(epoch from e.end_at - r.started_at),"
        "       e.title, e.summary, e.highlight"
        "  from event e join recording r on r.id = e.recording_id"
        " where e.recording_id = %s and e.level = 'activity' order by e.start_at",
        (recording_id,),
    )

    return [
        {
            "id": event_id,
            "start": float(start),
            "end": float(end),
            "title": title,
            "summary": summary,
            "highlight": highlight,
        }
        for event_id, start, end, title, summary, highlight in rows
    ]


def recording_event(conn: psycopg.Connection, recording_id: str) -> int | None:
    """Return the id of the event that sums up a whole recording, if it has one."""
    row = conn.execute(
        "select id from event where recording_id = %s and level = 'recording'", (recording_id,)
    ).fetchone()

    return row[0] if row else None


def save_recording_event(conn: psycopg.Connection, recording_id: str, title: str, overview: str) -> int:
    """Store the event spanning a whole recording, keeping its place in the day, and make it the root of its events."""
    event_id = recording_event(conn, recording_id)
    span = "select started_at, started_at + make_interval(secs => coalesce(duration_seconds, 0)) from recording where id = %s"
    start, end = conn.execute(span, (recording_id,)).fetchone()

    if event_id:
        conn.execute(
            "update event set start_at = %s, end_at = %s, title = %s, summary = %s where id = %s",
            (start, end, title, overview, event_id),
        )
    else:
        event_id = conn.execute(
            "insert into event (recording_id, level, start_at, end_at, title, summary)"
            " values (%s, 'recording', %s, %s, %s, %s) returning id",
            (recording_id, start, end, title, overview),
        ).fetchone()[0]

    conn.execute(
        "update event set parent_id = %s where recording_id = %s and parent_id is null and id <> %s"
        " and level in ('scene', 'activity', 'conversation')",
        (event_id, recording_id, event_id),
    )

    return event_id


def save_conversation(
    conn: psycopg.Connection, recording_id: str, start, end, title: str | None, summary: str, parent_id: int | None
) -> int:
    """Store one conversation of a recording under the activity it falls in, and return its id."""
    return conn.execute(
        "insert into event (recording_id, level, parent_id, start_at, end_at, title, summary)"
        " values (%s, 'conversation', %s, %s, %s, %s, %s) returning id",
        (recording_id, parent_id, start, end, title, summary),
    ).fetchone()[0]


def forget_activities(conn: psycopg.Connection, recording_id: str) -> None:
    """Delete a recording's activities and conversations, keeping its scenes under the recording."""
    conn.execute("delete from event where recording_id = %s and level = 'conversation'", (recording_id,))
    conn.execute(
        "update event set parent_id = %s where recording_id = %s and level = 'scene'",
        (recording_event(conn, recording_id), recording_id),
    )
    conn.execute("delete from event where recording_id = %s and level = 'activity'", (recording_id,))


def day_activities(conn: psycopg.Connection, start, end) -> list[dict]:
    """Return every activity that starts between two times, in order, with the recording it belongs to."""
    rows = conn.execute(
        "select recording_id, start_at, end_at, title, summary from event"
        " where level = 'activity' and start_at >= %s and start_at < %s order by start_at",
        (start, end),
    )

    return [{"recording_id": m, "start": s, "end": e, "title": t, "summary": su} for m, s, e, t, su in rows]


def save_day(conn: psycopg.Connection, day, start, end, title: str, summary: str, recording_ids: list[str]) -> int:
    """Store the summary of a day in place of any earlier one, make it the parent of its recordings, and return its id."""
    day_id = conn.execute(
        "insert into event (level, day, start_at, end_at, title, summary) values ('day', %s, %s, %s, %s, %s)"
        " on conflict (day) where level = 'day'"
        " do update set start_at = excluded.start_at, end_at = excluded.end_at, title = excluded.title,"
        " summary = excluded.summary returning id",
        (day, start, end, title, summary),
    ).fetchone()[0]
    conn.execute(
        "update event set parent_id = %s where level = 'recording' and recording_id = any(%s)", (day_id, recording_ids)
    )

    return day_id


DAY_SELECT = "select d.id, d.day, d.start_at, d.end_at, d.title, d.summary from event d"


def day_row(row) -> dict | None:
    return dict(zip(("id", "day", "start", "end", "title", "summary"), row)) if row else None


def recording_day(conn: psycopg.Connection, recording_id: str) -> dict | None:
    """Return the day a recording belongs to."""
    return day_row(
        conn.execute(
            f"{DAY_SELECT} join event r on r.parent_id = d.id"
            " where d.level = 'day' and r.level = 'recording' and r.recording_id = %s",
            (recording_id,),
        ).fetchone()
    )


def day_event(conn: psycopg.Connection, day_id: int) -> dict | None:
    """Return one day."""
    return day_row(conn.execute(f"{DAY_SELECT} where d.id = %s and d.level = 'day'", (day_id,)).fetchone())


def forget_day_if_empty(conn: psycopg.Connection, day_id: int) -> bool:
    """Delete a day and its fact if none of its recordings are left, and return whether it was deleted."""
    if conn.execute("select 1 from event where parent_id = %s and level = 'recording'", (day_id,)).fetchone():
        return False

    conn.execute("delete from fact where event_id = %s", (day_id,))
    conn.execute("delete from event where id = %s and level = 'day'", (day_id,))

    return True
