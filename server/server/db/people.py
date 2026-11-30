"""People and the faces seen of them."""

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
    """Return each person's summed face embedding, keyed by person id."""
    import numpy as np

    rows = conn.execute("select person_id, sum(embedding)::text from face group by person_id")

    return {person_id: np.array([float(v) for v in total.strip("[]").split(",")]) for person_id, total in rows}


def new_person(conn: psycopg.Connection) -> int:
    """Create an unnamed person and return their id."""
    (person_id,) = conn.execute("insert into person default values returning id").fetchone()

    return person_id


def save_face(conn: psycopg.Connection, frame_id: int, person_id: int, box, score: float, vector: str) -> None:
    """Store one face found in a frame."""
    conn.execute(
        "insert into face (frame_id, person_id, x, y, w, h, score, embedding) values (%s, %s, %s, %s, %s, %s, %s, %s)",
        (frame_id, person_id, *box, score, vector),
    )


def remove_faceless_people(conn: psycopg.Connection) -> None:
    """Delete unnamed people who no longer have any faces."""
    conn.execute("delete from person p where name is null and not exists (select 1 from face where person_id = p.id)")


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
        "       (select f2.id from face f2 where f2.person_id = p.id order by f2.w * f2.h * f2.score desc limit 1)"
        "  from person p join face f on f.person_id = p.id join frame fr on fr.id = f.frame_id"
        " where %(id)s::bigint is null or p.id = %(id)s::bigint"
        " group by p.id having %(passers_by)s or p.name is not null or count(distinct fr.recording_id) > 1"
        " order by count(f.id) desc, p.id limit %(limit)s offset %(offset)s",
        {"id": person_id, "limit": limit, "offset": offset, "passers_by": passers_by},
    )

    return [
        {"id": person_id, "name": name, "faces": faces, "first_seen": first, "last_seen": last, "face_id": face_id}
        for person_id, name, faces, first, last, face_id in rows
    ]


def person_recording_ids(conn: psycopg.Connection, person_id: int) -> list[str]:
    """Return the recordings a person appears in or is heard in."""
    rows = conn.execute(
        "select fr.recording_id from face f join frame fr on fr.id = f.frame_id where f.person_id = %(id)s"
        " union select recording_id from speech_line where person_id = %(id)s",
        {"id": person_id},
    )

    return [recording_id for (recording_id,) in rows]


def person_name(conn: psycopg.Connection, person_id: int) -> tuple[bool, str | None]:
    """Return whether a person exists and their name, if they have one."""
    row = conn.execute("select name from person where id = %s", (person_id,)).fetchone()

    return (row is not None, row[0] if row else None)


def name_person(conn: psycopg.Connection, person_id: int, name: str | None) -> bool:
    """Set or clear a person's name. Return whether they exist."""
    return conn.execute("update person set name = %s where id = %s", (name, person_id)).rowcount > 0


def merge_people(conn: psycopg.Connection, person_id: int, into: int) -> None:
    """Move every face and speech line of one person to another, then delete the first."""
    with conn.transaction():
        conn.execute("update face set person_id = %s where person_id = %s", (into, person_id))
        conn.execute("update speech_line set person_id = %s where person_id = %s", (into, person_id))
        conn.execute(
            "update person set name = coalesce(name, (select name from person where id = %s)) where id = %s",
            (person_id, into),
        )
        conn.execute("delete from person where id = %s", (person_id,))


def forget_person(conn: psycopg.Connection, person_id: int) -> bool:
    """Delete a person and every face of them. Return whether they existed."""
    return conn.execute("delete from person where id = %s", (person_id,)).rowcount > 0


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
        "  left join sighting s on s.frame_id = fr.id"
        "   and s.thing_id = (select id from thing where person_id = %(person)s)"
        " where f.person_id = %(person)s"
        " order by coalesce(s.event_id::text, fr.recording_id), f.w * f.h * f.score desc",
        {"person": person_id},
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
        "               where f.person_id = %s and fr.recording_id = m.id)"
        " order by m.started_at desc",
        (person_id,),
    )

    return [
        {"id": recording_id, "title": title, "started_at": started_at, "duration_seconds": duration}
        for recording_id, title, started_at, duration in rows
    ]
