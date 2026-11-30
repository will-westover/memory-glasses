"""Names of people, rooms and places: swapping a new name into what is already written, without asking a model to
write it again, and a command line to list, name, merge and forget people.

uv run python -m server.names list
uv run python -m server.names name <id> "Sam"
uv run python -m server.names merge <id> <into id>
uv run python -m server.names forget <id>
"""

import argparse
import re
import sys

import psycopg

from server import db
from server.shared import llm


def replaced(text: str | None, old: str, new: str) -> str | None:
    """Return the text with every whole-word use of an old name swapped for a new one."""
    if text is None:
        return None

    return re.sub(rf"(?<!\w){re.escape(old)}(?!\w)", lambda _: new, text)


def rename_in_facts(conn: psycopg.Connection, facts: list[tuple], old: str, new: str) -> int:
    """Swap a name in the given (id, text, title) facts, embed the changed ones again, and return how many changed."""
    changed = [
        (fact_id, replaced(text, old, new), replaced(title, old, new))
        for fact_id, text, title in facts
        if replaced(text, old, new) != text or replaced(title, old, new) != title
    ]

    if not changed:
        return 0

    vectors = llm.embed(conn, [text for _, text, _ in changed], "embed-rename")

    with conn.cursor() as cursor:
        cursor.executemany(
            "update fact set text = %s, title = %s, embedding = %s::halfvec where id = %s",
            [(text, title, vector, fact_id) for (fact_id, text, title), vector in zip(changed, vectors)],
        )

    return len(changed)


def rename_person(conn: psycopg.Connection, recording_ids: list[str], person_id: int, old: str, new: str) -> int:
    """Swap a person's old name for the new one in the facts of the given recordings."""
    facts = conn.execute("select id, text, title from fact where recording_id = any(%s)", (recording_ids,)).fetchall()
    conn.execute("update thing set name = %s where person_id = %s", (new, person_id))
    rename_in_scenes(conn, recording_ids, old, new)
    rename_things(conn, recording_ids, old, new)

    return rename_in_facts(conn, facts, old, new)


def rename_in_scenes(conn: psycopg.Connection, recording_ids: list[str], old: str, new: str) -> None:
    """Swap a name in the events of the given recordings and their days, and in the recordings' titles."""
    rows = conn.execute(
        "select id, title, summary from event where recording_id = any(%(ids)s) or (level = 'day' and day in"
        " (select (started_at at time zone current_setting('TimeZone'))::date from recording where id = any(%(ids)s)))",
        {"ids": recording_ids},
    ).fetchall()

    with conn.cursor() as cursor:
        cursor.executemany(
            "update event set title = %s, summary = %s where id = %s",
            [(replaced(title, old, new), replaced(summary, old, new), event_id) for event_id, title, summary in rows],
        )

    conn.execute(
        "update recording r set title = e.title, overview = e.summary from event e"
        " where e.recording_id = r.id and e.level = 'recording' and r.id = any(%s)",
        (recording_ids,),
    )


def rename_things(conn: psycopg.Connection, recording_ids: list[str], old: str, new: str) -> None:
    """Swap a name in the things seen in the given recordings, like a top worn by someone, and embed them again."""
    rows = conn.execute(
        "select distinct e.id, e.name, e.details from thing e join sighting s on s.thing_id = e.id"
        " join frame f on f.id = s.frame_id where e.kind = 'object' and f.recording_id = any(%s)",
        (recording_ids,),
    ).fetchall()
    changed = [
        (thing_id, replaced(name, old, new), replaced(details, old, new))
        for thing_id, name, details in rows
        if replaced(name, old, new) != name or replaced(details, old, new) != details
    ]

    if not changed:
        return

    vectors = llm.embed(conn, [f"{name}: {details or ''}" for _, name, details in changed], "embed-rename")

    with conn.cursor() as cursor:
        cursor.executemany(
            "update thing set name = %s, details = %s, embedding = %s::halfvec where id = %s",
            [(name, details, vector, thing_id) for (thing_id, name, details), vector in zip(changed, vectors)],
        )


def move_person_thing(conn: psycopg.Connection, person_id: int, into: int) -> None:
    """Make every sighting and fact of one person's thing belong to the person they are being merged into."""
    things = dict(conn.execute("select person_id, id from thing where person_id = any(%s)", ([person_id, into],)))
    moving, staying = things.get(person_id), things.get(into)

    if moving and staying:
        conn.execute("update sighting set thing_id = %s where thing_id = %s", (staying, moving))
        conn.execute("update fact set thing_id = %s where thing_id = %s", (staying, moving))
        conn.execute("delete from thing where id = %s", (moving,))
    elif moving:
        conn.execute("update thing set person_id = %s where id = %s", (into, moving))


def rename_room(conn: psycopg.Connection, room_id: int, old: str, new: str) -> int:
    """Swap a room's old name for the new one in the facts made from photos taken in it."""
    facts = conn.execute(
        "select distinct f.id, f.text, f.title from fact f join fact_frame ff on ff.fact_id = f.id"
        " join frame fr on fr.id = ff.frame_id where fr.room_id = %s",
        (room_id,),
    ).fetchall()

    return rename_in_facts(conn, facts, f"Room: {old}", f"Room: {new}")


def rename_place(conn: psycopg.Connection, recording_ids: list[str], old: str, new: str) -> int:
    """Swap a place's old name for the new one in the facts of the recordings recorded there."""
    facts = conn.execute("select id, text, title from fact where recording_id = any(%s)", (recording_ids,)).fetchall()

    return rename_in_facts(conn, facts, f"At {old}", f"At {new}")


def main() -> int:
    from server.ingest.facts import build_facts

    parser = argparse.ArgumentParser(description="Name, merge and forget people.")
    commands = parser.add_subparsers(dest="command", required=True)

    commands.add_parser("list")

    name = commands.add_parser("name")
    name.add_argument("person_id", type=int)
    name.add_argument("name")

    merge = commands.add_parser("merge")
    merge.add_argument("person_id", type=int)
    merge.add_argument("into", type=int)

    forget = commands.add_parser("forget")
    forget.add_argument("person_id", type=int)
    args = parser.parse_args()

    with db.connect() as conn:
        rebuild: list[str] = []

        if args.command == "name":
            _, old = db.person_name(conn, args.person_id)
            db.name_person(conn, args.person_id, args.name)

            if old and old != args.name:
                rename_person(conn, db.person_recording_ids(conn, args.person_id), args.person_id, old, args.name)
            elif not old:
                rebuild = db.person_recording_ids(conn, args.person_id)
        elif args.command == "merge":
            (_, name), (_, into_name) = db.person_name(conn, args.person_id), db.person_name(conn, args.into)
            recordings, into_recordings = (
                db.person_recording_ids(conn, args.person_id),
                db.person_recording_ids(conn, args.into),
            )
            move_person_thing(conn, args.person_id, args.into)
            db.merge_people(conn, args.person_id, args.into)

            if name and into_name and name != into_name:
                rename_person(conn, recordings, args.into, name, into_name)
            elif name and not into_name:
                rebuild = into_recordings
            elif into_name and not name:
                rebuild = recordings
        elif args.command == "forget":
            rebuild = db.person_recording_ids(conn, args.person_id)
            db.forget_person(conn, args.person_id)

        conn.commit()

        for recording_id in rebuild:
            build_facts(conn, recording_id)

        for person in db.list_people(conn):
            print(
                f"{person['id']:>4}  {person['name'] or '(unnamed)':<20} {person['faces']:>4} faces"
                f"  last seen {person['last_seen'].astimezone():%a %d %b %H:%M}"
            )

    return 0


if __name__ == "__main__":
    sys.exit(main())
