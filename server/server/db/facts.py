"""Facts, the rows search returns, and each recording's overview."""

import psycopg

from server.db.world import save_recording_event


def replace_facts(conn: psycopg.Connection, recording_id: str, facts: list[dict], vectors: list[str]) -> None:
    """Store a recording's facts and the frames each covers, replacing any earlier ones but its day's; rebuilds of one
    recording wait in turn."""
    conn.execute("select pg_advisory_xact_lock(hashtext('facts:' || %s))", (recording_id,))
    conn.execute("delete from fact where recording_id = %s and kind <> 'day'", (recording_id,))

    with conn.cursor() as cursor:
        cursor.executemany(
            "insert into fact (recording_id, frame_id, kind, at, offset_seconds, end_offset_seconds, text, title, embedding,"
            " thing_id, event_id) values (%s, %s, %s, %s, %s, %s, %s, %s, %s::halfvec, %s, %s) returning id",
            [
                (
                    recording_id,
                    fact["frame_id"],
                    fact["kind"],
                    fact["at"],
                    fact["offset_seconds"],
                    fact["end_offset_seconds"],
                    fact["text"],
                    fact.get("title"),
                    vector,
                    fact.get("thing_id"),
                    fact.get("event_id"),
                )
                for fact, vector in zip(facts, vectors)
            ],
            returning=True,
        )
        fact_ids = []

        while True:
            fact_ids.append(cursor.fetchone()[0])

            if not cursor.nextset():
                break

        cursor.executemany(
            "insert into fact_frame (fact_id, frame_id) values (%s, %s)",
            [(fact_id, frame_id) for fact_id, fact in zip(fact_ids, facts) for frame_id in fact["frame_ids"]],
        )


FACT_SELECT = (
    "select fact.id, fact.kind, fact.at, recording.id, fact.offset_seconds,"
    "       coalesce(fact.end_offset_seconds, fact.offset_seconds), fact.text,"
    "       coalesce(frame.image_path, best.image_path, closest.image_path), frame.x, frame.z, room.name,"
    "       fact.frame_id, coalesce(thing.merged_into, fact.thing_id), fact.event_id,"
    "       recording.title, recording.started_at, recording.duration_seconds"
    "  from fact left join frame on frame.id = fact.frame_id left join thing on thing.id = fact.thing_id"
    "  left join lateral ("
    "    select earliest.recording_id from event earliest"
    "     where fact.recording_id is null and earliest.parent_id = fact.event_id and earliest.level = 'recording'"
    "     order by earliest.start_at limit 1"
    "  ) day_recording on true"
    "  join recording on recording.id = coalesce(fact.recording_id, day_recording.recording_id)"
    "  left join room on room.id = frame.room_id"
    "  left join lateral ("
    "    select seen.image_path from fact_frame covered join frame seen on seen.id = covered.frame_id"
    "      join fact shown on shown.frame_id = seen.id and shown.kind = 'frame'"
    "     where fact.frame_id is null and covered.fact_id = fact.id"
    "     order by shown.embedding <=> fact.embedding limit 1"
    "  ) best on true"
    "  left join lateral ("
    "    select near.image_path from frame near"
    "     where fact.frame_id is null and best.image_path is null and near.recording_id = recording.id"
    "       and near.captioned_at is not null"
    "     order by abs(extract(epoch from near.captured_at - fact.at)) limit 1"
    "  ) closest on true"
)

IN_RECORDINGS = (
    "(%(recordings)s::text[] is null or fact.recording_id = any(%(recordings)s::text[])"
    " or (fact.recording_id is null and exists (select 1 from event part where part.parent_id = fact.event_id"
    "     and part.level = 'recording' and part.recording_id = any(%(recordings)s::text[]))))"
)

ENDS_AT = (
    "fact.at + make_interval(secs => coalesce(fact.end_offset_seconds, fact.offset_seconds) - fact.offset_seconds)"
)


def fact_rows(rows) -> list[dict]:
    return [
        {
            "id": fact_id,
            "kind": kind,
            "at": at,
            "recording_id": recording_id,
            "offset_seconds": float(offset),
            "end_offset_seconds": float(end),
            "text": text,
            "image_path": image_path,
            "position": [x, z] if x is not None else None,
            "room": room,
            "frame_id": frame_id,
            "thing_id": thing_id,
            "event_id": event_id,
            "recording_title": recording_title,
            "recording_start": recording_start,
            "recording_seconds": float(recording_seconds or 0),
        }
        for (
            fact_id,
            kind,
            at,
            recording_id,
            offset,
            end,
            text,
            image_path,
            x,
            z,
            room,
            frame_id,
            thing_id,
            event_id,
            recording_title,
            recording_start,
            recording_seconds,
        ) in rows
    ]


def nearby_facts(conn: psycopg.Connection, fact_id: int, metres: float, limit: int = 12) -> list[dict]:
    """Return what was seen within `metres` of where a fact's frame was taken, in the same mapped place, newest first."""
    return fact_rows(
        conn.execute(
            "with origin as ("
            "    select frame.x, frame.z, frame.recording_id, fs.place_id, fs.in_place_map from fact"
            "      join frame on frame.id = fact.frame_id left join frame_visit fs on fs.frame_id = frame.id"
            "     where fact.id = %(id)s and frame.x is not null)"
            f" {FACT_SELECT} left join frame_visit fs on fs.frame_id = frame.id, origin"
            " where frame.x is not null and fact.id <> %(id)s and fact.kind in ('frame', 'object', 'text', 'person')"
            "   and (frame.recording_id = origin.recording_id"
            "        or (fs.place_id = origin.place_id and fs.in_place_map and origin.in_place_map))"
            "   and sqrt(power(frame.x - origin.x, 2) + power(frame.z - origin.z, 2)) <= %(metres)s"
            " order by fact.at desc limit %(limit)s",
            {"id": fact_id, "metres": metres, "limit": limit},
        )
    )


def latest_thing_facts(conn: psycopg.Connection, thing_ids: list[int]) -> list[dict]:
    """Return the latest object fact about each of some things, in the order the things are given."""
    rows = fact_rows(
        conn.execute(
            f"{FACT_SELECT} where fact.id in (select distinct on (thing_id) id from fact"
            "  where thing_id = any(%s) and kind = 'object' order by thing_id, at desc)",
            (thing_ids,),
        )
    )
    order = {thing_id: index for index, thing_id in enumerate(thing_ids)}

    return sorted(rows, key=lambda fact: order.get(fact.get("thing_id"), len(order)))


def thing_facts(conn: psycopg.Connection, fact_id: int, limit: int = 30) -> list[dict]:
    """Return the facts about the same thing or person as one fact, across every recording, oldest first."""
    return fact_rows(
        conn.execute(
            f"{FACT_SELECT} where coalesce(thing.merged_into, fact.thing_id) = ("
            "    select coalesce(e.merged_into, e.id) from fact f join thing e on e.id = f.thing_id where f.id = %s)"
            " and fact.kind in ('object', 'person', 'change') order by fact.at desc limit %s",
            (fact_id, limit),
        )
    )[::-1]


def facts_by_id(conn: psycopg.Connection, fact_ids: list[int]) -> list[dict]:
    """Return the facts with these ids."""
    return fact_rows(conn.execute(f"{FACT_SELECT} where fact.id = any(%s)", (fact_ids,)))


def timeline(conn: psycopg.Connection, start, end, recordings: list[str] | None = None) -> list[dict]:
    """Return the frames, speech and scenes that overlap two times, in order, from only the given recordings if named."""
    return fact_rows(
        conn.execute(
            f"{FACT_SELECT} where fact.at <= %(end)s and {ENDS_AT} >= %(start)s"
            " and fact.kind in ('frame', 'speech', 'scene', 'recording', 'activity', 'conversation', 'day', 'change')"
            f" and {IN_RECORDINGS} order by fact.at, fact.id",
            {"start": start, "end": end, "recordings": recordings},
        )
    )


def fact_vectors(
    conn: psycopg.Connection, recording_id: str | None = None, event_id: int | None = None
) -> dict[str, str]:
    """Return the embedding of each text a recording's facts, or one event's, already have."""
    rows = conn.execute(
        "select text, embedding::text from fact where recording_id = %s or event_id = %s", (recording_id, event_id)
    )

    return dict(rows.fetchall())


def replace_day_fact(conn: psycopg.Connection, day: dict, fact: dict, vector: str) -> None:
    """Store the one fact about a day, belonging to the day's event, in place of any earlier one."""
    conn.execute("delete from fact where kind = 'day' and (event_id = %s or event_id is null)", (day["id"],))
    conn.execute(
        "insert into fact (kind, at, offset_seconds, end_offset_seconds, text, title, embedding, event_id)"
        " values ('day', %s, %s, %s, %s, %s, %s::halfvec, %s)",
        (
            fact["at"],
            fact["offset_seconds"],
            fact["end_offset_seconds"],
            fact["text"],
            fact["title"],
            vector,
            day["id"],
        ),
    )


def recording_length(conn: psycopg.Connection, recording_id: str) -> float:
    """Return how long a recording ran, in seconds."""
    return float(
        conn.execute("select duration_seconds from recording where id = %s", (recording_id,)).fetchone()[0] or 0
    )


def save_overview(conn: psycopg.Connection, recording_id: str, title: str, overview: str) -> None:
    """Store a recording's title and overview, on the recording and as its event."""
    conn.execute("update recording set title = %s, overview = %s where id = %s", (title, overview, recording_id))
    save_recording_event(conn, recording_id, title, overview)


def recordings_without_title(conn: psycopg.Connection) -> list[str]:
    """Return the recordings that have scenes but no title yet, oldest first."""
    rows = conn.execute(
        "select m.id from recording m where m.title is null"
        " and exists (select 1 from event e where e.recording_id = m.id and e.level = 'scene') order by m.started_at"
    )

    return [recording_id for (recording_id,) in rows]


def recording_overview(conn: psycopg.Connection, recording_id: str) -> tuple:
    """Return (title, overview) for a recording."""
    return conn.execute("select title, overview from recording where id = %s", (recording_id,)).fetchone() or (
        None,
        None,
    )


def scene_titles(conn: psycopg.Connection, recording_id: str) -> dict[int, str]:
    """Return the title of each of a recording's scene facts, by fact id."""
    rows = conn.execute(
        "select id, title from fact where recording_id = %s and kind = 'scene' and title is not null", (recording_id,)
    )

    return dict(rows.fetchall())


def scene_facts(conn: psycopg.Connection, recording_id: str) -> list[dict]:
    """Return a recording's scene facts, in order."""
    return fact_rows(
        conn.execute(
            f"{FACT_SELECT} where fact.recording_id = %s and fact.kind = 'scene' order by fact.at", (recording_id,)
        )
    )


def frame_fact(conn: psycopg.Connection, frame_id: int) -> dict | None:
    """Return the fact that describes a frame as a whole."""
    found = fact_rows(
        conn.execute(f"{FACT_SELECT} where fact.frame_id = %s and fact.kind = 'frame' limit 1", (frame_id,))
    )

    return found[0] if found else None


def source_details(conn: psycopg.Connection, facts: list[dict]) -> dict:
    """Return, for each fact id, the people in the frames it covers, its place, and for speech its speaker."""
    ids = [fact["id"] for fact in facts]
    rows = conn.execute(
        "select f.id, p.id, p.name, p.lat, p.lon,"
        "       (select coalesce(json_agg(distinct jsonb_build_object('id', pe.id, 'name', pe.name)), '[]')"
        "          from face fa join thing t on t.id = fa.thing_id join thing pe on pe.id = coalesce(t.merged_into, t.id)"
        "         where fa.frame_id = f.frame_id"
        "            or fa.frame_id in (select ff.frame_id from fact_frame ff where ff.fact_id = f.id)),"
        "       (select a.speaker from speech_line a where a.recording_id = f.recording_id"
        "         and a.offset_seconds >= f.offset_seconds - 0.01 order by a.offset_seconds limit 1),"
        "       f.end_offset_seconds"
        "  from fact f"
        "  left join visit s on s.recording_id = f.recording_id and f.at between s.start_at and s.end_at"
        "  left join place p on p.id = s.place_id"
        " where f.id = any(%s)",
        (ids,),
    )

    return {
        fact_id: {
            "people": people,
            "speaker": speaker,
            "end_seconds": float(end) if end is not None else None,
            "place": {"id": place_id, "name": name, "lat": lat, "lon": lon} if place_id else None,
        }
        for fact_id, place_id, name, lat, lon, people, speaker, end in rows
    }


def recent_facts(conn: psycopg.Connection, limit: int = 20) -> list[dict]:
    """Return the newest overviews (days, recordings, activities and conversations), newest first."""
    return fact_rows(
        conn.execute(
            f"{FACT_SELECT} where fact.kind in ('day', 'recording', 'activity', 'conversation')"
            " order by fact.at desc limit %s",
            (limit,),
        )
    )
