"""List, save or delete recordings: python -m server.db list | save <recording folder> | delete <recording id>..."""

import shutil
import sys
from pathlib import Path

import psycopg

from server.shared import storage
from server.shared.config import DATA_DIR, minutes_seconds
from server.db.core import connect
from server.db.recordings import delete_recording, list_recordings, save_recording
from server.db.places import drop_unused_rooms_and_places
from server.db.world import day_event, forget_day_if_empty, recording_day
from server.ingest.activities import write_day
from server.ingest.facts import project_day


USAGE = "usage: python -m server.db list | save <recording folder> | delete <recording id>..."


def print_recordings(rows: list[tuple]) -> None:
    print(f"{'recording':<21} {'source':<10} {'length':>7} {'frames':>7}  sound")

    for recording_id, source, _started_at, duration, frames, has_sound, _lat, _lon, _title, _place in rows:
        print(
            f"{recording_id:<21} {source:<10} {minutes_seconds(duration):>7} {frames:>7}  {'yes' if has_sound else 'no'}"
        )

    if not rows:
        print("(no recordings yet)")


def delete_recordings(conn: psycopg.Connection, recording_ids: list[str]) -> None:
    """Delete recordings from the database, then their files from R2 and this Mac, and write their days again or
    delete the days left with no recordings."""
    for recording_id in recording_ids:
        day = recording_day(conn, recording_id)
        glasses_uploads = delete_recording(conn, recording_id)
        drop_unused_rooms_and_places(conn)
        conn.commit()

        if day and not forget_day_if_empty(conn, day["id"]):
            write_day(conn, day["day"])
            project_day(conn, day_event(conn, day["id"]))

        conn.commit()

        for folder in [DATA_DIR / "moments" / recording_id] + [DATA_DIR / "glasses" / name for name in glasses_uploads]:
            storage.delete_folder(folder)
            shutil.rmtree(folder, ignore_errors=True)

        print(f"Deleted {recording_id} and {len(glasses_uploads)} glasses upload(s).")


def main() -> int:
    command = sys.argv[1] if len(sys.argv) > 1 else "list"

    try:
        conn = connect()
    except psycopg.OperationalError:
        print("error: can't reach the database. Check DATABASE_URL in server/.env.", file=sys.stderr)
        return 1

    with conn:
        if command == "save" and len(sys.argv) == 3:
            saved = save_recording(conn, Path(sys.argv[2]))
            print(
                f"Saved {saved['frames']} frames. {saved['captions_kept']} captions kept, {saved['captions_lost']} lost."
            )
        elif command == "delete" and len(sys.argv) > 2:
            delete_recordings(conn, sys.argv[2:])
        elif command == "list":
            print_recordings(list_recordings(conn))
        else:
            print(USAGE, file=sys.stderr)
            return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
