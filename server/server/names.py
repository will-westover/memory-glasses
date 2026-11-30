"""Names of people, rooms and places: a new name is swapped into what the model already wrote, without asking it to
write anything again, and the facts are written again from that; and a command line to list, name, merge and forget
people.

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
from server.ingest.facts import project_recordings
from server.shared import llm


def replaced(text: str | None, old: str, new: str) -> str | None:
    """Return the text with every whole-word use of an old name swapped for a new one."""
    if text is None:
        return None

    return re.sub(rf"(?<!\w){re.escape(old)}(?!\w)", lambda _: new, text)


def swap_in_rows(conn: psycopg.Connection, table: str, columns: list[str], rows: list[tuple], old: str, new: str) -> list:
    """Swap a name in the given columns of (id, *columns) rows of a table, and return the rows that changed."""
    changed = [
        (row_id, *[replaced(value, old, new) for value in values])
        for row_id, *values in rows
        if any(replaced(value, old, new) != value for value in values)
    ]

    with conn.cursor() as cursor:
        cursor.executemany(
            f"update {table} set {', '.join(f'{column} = %s' for column in columns)} where id = %s",
            [(*values, row_id) for row_id, *values in changed],
        )

    return changed


def rename_person(conn: psycopg.Connection, recording_ids: list[str], person_id: int, old: str, new: str) -> None:
    """Swap a person's old name for the new one in what was written about the given recordings, and write their facts
    again."""
    conn.execute("update thing set name = %s where person_id = %s", (new, person_id))

    events = conn.execute(
        "select id, title, summary from event where recording_id = any(%(ids)s) or (level = 'day' and day in"
        " (select (started_at at time zone current_setting('TimeZone'))::date from recording where id = any(%(ids)s)))",
        {"ids": recording_ids},
    ).fetchall()
    swap_in_rows(conn, "event", ["title", "summary"], events, old, new)
    conn.execute(
        "update recording r set title = e.title, overview = e.summary from event e"
        " where e.recording_id = r.id and e.level = 'recording' and r.id = any(%s)",
        (recording_ids,),
    )

    sightings = conn.execute(
        "select s.id, s.name, s.place, s.details, s.change from sighting s join frame f on f.id = s.frame_id"
        " where f.recording_id = any(%s)",
        (recording_ids,),
    ).fetchall()
    swap_in_rows(conn, "sighting", ["name", "place", "details", "change"], sightings, old, new)

    things = conn.execute(
        "select distinct e.id, e.name, e.details from thing e join sighting s on s.thing_id = e.id"
        " join frame f on f.id = s.frame_id where e.kind = 'object' and f.recording_id = any(%s)",
        (recording_ids,),
    ).fetchall()
    changed = swap_in_rows(conn, "thing", ["name", "details"], things, old, new)

    if changed:
        vectors = llm.embed(conn, [f"{name}: {details or ''}" for _, name, details in changed], "embed-rename")
        db.save_thing_vectors(conn, {thing_id: vector for (thing_id, *_), vector in zip(changed, vectors)})

    conn.commit()
    project_recordings(conn, recording_ids)


def move_person_thing(conn: psycopg.Connection, person_id: int, into: int) -> None:
    """Make every sighting of one person's thing belong to the person they are being merged into."""
    things = dict(conn.execute("select person_id, id from thing where person_id = any(%s)", ([person_id, into],)))
    moving, staying = things.get(person_id), things.get(into)

    if moving and staying:
        conn.execute("update sighting set thing_id = %s where thing_id = %s", (staying, moving))
        conn.execute("delete from thing where id = %s", (moving,))
    elif moving:
        conn.execute("update thing set person_id = %s where id = %s", (into, moving))


def merge_person(conn: psycopg.Connection, person_id: int, into: int) -> list[str]:
    """Treat two people as one and write the facts of their recordings again; return the recordings that need the model
    again because someone in them now has a name for the first time."""
    (_, name), (_, into_name) = db.person_name(conn, person_id), db.person_name(conn, into)
    recordings, into_recordings = db.person_recording_ids(conn, person_id), db.person_recording_ids(conn, into)

    move_person_thing(conn, person_id, into)
    db.merge_people(conn, person_id, into)

    if name and into_name and name != into_name:
        rename_person(conn, recordings, into, name, into_name)

        return []

    rebuild = into_recordings if name and not into_name else recordings if into_name and not name else []
    conn.commit()
    project_recordings(conn, [recording_id for recording_id in recordings if recording_id not in rebuild])

    return rebuild


def main() -> int:
    from server.ingest.world import build_world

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
            rebuild = merge_person(conn, args.person_id, args.into)
        elif args.command == "forget":
            rebuild = db.person_recording_ids(conn, args.person_id)
            db.forget_person(conn, args.person_id)

        conn.commit()

        for recording_id in rebuild:
            build_world(conn, recording_id)

        for person in db.list_people(conn):
            print(
                f"{person['id']:>4}  {person['name'] or '(unnamed)':<20} {person['faces']:>4} faces"
                f"  last seen {person['last_seen'].astimezone():%a %d %b %H:%M}"
            )

    return 0


if __name__ == "__main__":
    sys.exit(main())
