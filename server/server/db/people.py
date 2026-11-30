"""People, each a thing of kind person, and the faces seen of them."""

import psycopg


def frame_images(conn: psycopg.Connection, recording_id: str) -> list[tuple]:
    """Return (frame id, image path) for every frame of a recording, oldest first."""
    return conn.execute(
        "select id, image_path from frame where recording_id = %s order by captured_at", (recording_id,)
    ).fetchall()


def clear_faces(conn: psycopg.Connection, recording_id: str) -> None:
    """Delete the faces found in a recording's frames."""
    conn.execute("delete from face where frame_id in (select id from frame where recording_id = %s)", (recording_id,))


def person_embedding_sums(conn: psycopg.Connection) -> dict:
    """Return each person's summed face embedding, keyed by the thing they are, following merges."""
    import numpy as np

    rows = conn.execute(
        "select coalesce(t.merged_into, t.id), sum(f.embedding)::text from face f join thing t on t.id = f.thing_id"
        " group by 1"
    )

    return {person_id: np.array([float(v) for v in total.strip("[]").split(",")]) for person_id, total in rows}


def new_person(conn: psycopg.Connection) -> int:
    """Create an unnamed person and return their id."""
    (person_id,) = conn.execute("insert into thing (kind) values ('person') returning id").fetchone()

    return person_id


def save_face(conn: psycopg.Connection, frame_id: int, person_id: int, box, score: float, vector: str) -> None:
    """Store one face found in a frame."""
    conn.execute(
        "insert into face (frame_id, thing_id, x, y, w, h, score, embedding) values (%s, %s, %s, %s, %s, %s, %s, %s)",
        (frame_id, person_id, *box, score, vector),
    )


def remove_faceless_people(conn: psycopg.Connection) -> None:
    """Delete unnamed people who no longer have any faces and nobody was merged into."""
    conn.execute(
        "delete from thing p where p.kind = 'person' and p.name is null"
        " and not exists (select 1 from face where thing_id = p.id)"
        " and not exists (select 1 from thing other where other.merged_into = p.id)"
    )


def person_root(conn: psycopg.Connection, person_id: int) -> int | None:
    """Return the person a person id now stands for, following a merge, or None if there is no such person."""
    row = conn.execute(
        "select coalesce(merged_into, id) from thing where id = %s and kind = 'person'", (person_id,)
    ).fetchone()

    return row[0] if row else None


def list_people(
    conn: psycopg.Connection,
    person_id: int | None = None,
    limit: int | None = None,
    offset: int = 0,
    passers_by: bool = True,
) -> list[dict]:
    """Return people most seen first, a page at a time, or just one, with a face count, when they were seen, and
    their clearest face. Without passers_by, unnamed people seen in only one recording are left out."""
    rows = conn.execute(
        "select p.id, p.name, count(f.id), min(fr.captured_at), max(fr.captured_at),"
        "       (select f2.id from face f2 join thing t2 on t2.id = f2.thing_id"
        "         where coalesce(t2.merged_into, t2.id) = p.id order by f2.w * f2.h * f2.score desc limit 1)"
        "  from thing p join thing t on coalesce(t.merged_into, t.id) = p.id"
        "  join face f on f.thing_id = t.id join frame fr on fr.id = f.frame_id"
        " where p.kind = 'person' and p.merged_into is null"
        "   and (%(id)s::bigint is null or p.id = (select coalesce(merged_into, id) from thing where id = %(id)s::bigint))"
        " group by p.id having %(passers_by)s or p.name is not null or count(distinct fr.recording_id) > 1"
        " order by count(f.id) desc, p.id limit %(limit)s offset %(offset)s",
        {"id": person_id, "limit": limit, "offset": offset, "passers_by": passers_by},
    )

    return [
        {"id": person_id, "name": name, "faces": faces, "first_seen": first, "last_seen": last, "face_id": face_id}
        for person_id, name, faces, first, last, face_id in rows
    ]


PERSON_THINGS = "select id from thing where coalesce(merged_into, id) = %(id)s"


def person_recording_ids(conn: psycopg.Connection, person_id: int) -> list[str]:
    """Return the recordings a person appears in or is heard in."""
    rows = conn.execute(
        "select fr.recording_id from face f join frame fr on fr.id = f.frame_id"
        f" where f.thing_id in ({PERSON_THINGS})"
        f" union select recording_id from speech_line where thing_id in ({PERSON_THINGS})",
        {"id": person_id},
    )

    return [recording_id for (recording_id,) in rows]


def person_name(conn: psycopg.Connection, person_id: int) -> tuple[bool, str | None]:
    """Return whether a person exists and their name, if they have one."""
    row = conn.execute("select name from thing where id = %s and kind = 'person'", (person_id,)).fetchone()

    return (row is not None, row[0] if row else None)


def name_person(conn: psycopg.Connection, person_id: int, name: str | None) -> bool:
    """Set or clear a person's name. Return whether they exist."""
    return conn.execute("update thing set name = %s where id = %s and kind = 'person'", (name, person_id)).rowcount > 0


def merge_people(conn: psycopg.Connection, person_id: int, into: int) -> None:
    """Link one person, and everyone already linked to them, to another, who keeps the first one's name if they had
    none."""
    with conn.transaction():
        conn.execute(
            "update thing set merged_into = %(into)s where merged_into = %(id)s or id = %(id)s",
            {"id": person_id, "into": into},
        )
        conn.execute("update thing set merge_reason = 'merged by you' where id = %s", (person_id,))
        conn.execute(
            "update thing set name = coalesce(name, (select name from thing where id = %s)) where id = %s",
            (person_id, into),
        )


def forget_person(conn: psycopg.Connection, person_id: int) -> bool:
    """Delete a person, everyone merged into them, and every face of them. Return whether they existed."""
    return (
        conn.execute(
            "delete from thing where kind = 'person' and (id = %(id)s or merged_into = %(id)s)", {"id": person_id}
        ).rowcount
        > 0
    )


def face_crop(conn: psycopg.Connection, face_id: int) -> tuple | None:
    """Return (image path, x, y, w, h) for one face."""
    return conn.execute(
        "select fr.image_path, f.x, f.y, f.w, f.h from face f join frame fr on fr.id = f.frame_id where f.id = %s",
        (face_id,),
    ).fetchone()


def person_photos(conn: psycopg.Connection, person_id: int) -> list[dict]:
    """Return the clearest photo of a person from each scene they are in, newest first."""
    rows = conn.execute(
        "select distinct on (coalesce(s.event_id::text, fr.recording_id)) fr.id, fr.image_path, fr.captured_at,"
        "       fr.recording_id, extract(epoch from fr.captured_at - m.started_at)"
        "  from face f join frame fr on fr.id = f.frame_id join recording m on m.id = fr.recording_id"
        f"  left join sighting s on s.frame_id = fr.id and s.thing_id in ({PERSON_THINGS})"
        f" where f.thing_id in ({PERSON_THINGS})"
        " order by coalesce(s.event_id::text, fr.recording_id), f.w * f.h * f.score desc",
        {"id": person_id},
    )
    photos = [
        {"id": frame_id, "image_path": path, "at": at, "recording_id": recording_id, "offset_seconds": float(offset)}
        for frame_id, path, at, recording_id, offset in rows
    ]

    return sorted(photos, key=lambda photo: photo["at"], reverse=True)


def person_recordings(conn: psycopg.Connection, person_id: int) -> list[dict]:
    """Return the recordings a person is in, newest first, with title, start and length."""
    rows = conn.execute(
        "select m.id, m.title, m.started_at, m.duration_seconds from recording m"
        " where exists (select 1 from face f join frame fr on fr.id = f.frame_id"
        f"               where f.thing_id in ({PERSON_THINGS}) and fr.recording_id = m.id)"
        " order by m.started_at desc",
        {"id": person_id},
    )

    return [
        {"id": recording_id, "title": title, "started_at": started_at, "duration_seconds": duration}
        for recording_id, title, started_at, duration in rows
    ]
