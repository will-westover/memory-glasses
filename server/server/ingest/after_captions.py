"""Everything a recording goes through after its captions, in order: scenes and things, spots, links, changes (here
and in later recordings), overview, activities and conversations, the day, its facts, and last its goals.

uv run python -m server.ingest.after_captions <recording id>...
uv run python -m server.ingest.after_captions <recording id> --scenes
uv run python -m server.ingest.after_captions <recording id> --narratives
"""

import argparse
import sys

from server import db
from server.shared import llm
from server.shared.config import SUMMARY_MODEL
from server.ingest.activities import write_activities, write_day
from server.ingest.changes import write_changes
from server.ingest.facts import KINDS, project_facts
from server.ingest.goals import check_goals
from server.ingest.link.things import link_things
from server.ingest.overview import write_overview
from server.ingest.spots import find_spots
from server.ingest.world import build_scenes_and_things, narrate_again, print_scenes


def update_later_recordings(conn, recording_id: str) -> None:
    """Write again the changes and facts of later recordings that saw something this one saw."""
    for later in db.later_recordings_seeing_again(conn, recording_id):
        write_changes(conn, later)
        project_facts(conn, later)


def build_after_captions(conn, recording_id: str) -> dict[str, int]:
    """Run each step after captions, committing after each so a failure keeps what came before; count facts by kind."""
    llm.require_price(SUMMARY_MODEL)

    passages, frame_vectors = build_scenes_and_things(conn, recording_id)
    find_spots(conn, recording_id)
    conn.commit()

    for step in (link_things, write_changes, update_later_recordings, write_overview):
        step(conn, recording_id)
        conn.commit()

    day = write_activities(conn, recording_id, passages)
    conn.commit()

    if day:
        write_day(conn, day)
        conn.commit()

    counts = project_facts(conn, recording_id, frame_vectors)
    conn.commit()

    check_goals(conn, recording_id)
    conn.commit()

    return counts


def rewrite_narratives(conn, recording_id: str) -> int:
    """Write again the scenes with speech and every summary above them, keeping things and links; return scenes rewritten."""
    passages, rewritten = narrate_again(conn, recording_id)
    write_overview(conn, recording_id)
    day = write_activities(conn, recording_id, passages)

    if day:
        write_day(conn, day)

    project_facts(conn, recording_id)
    conn.commit()

    return rewritten


def main() -> int:
    parser = argparse.ArgumentParser(description="Build everything after captions for recordings, ending with facts.")
    parser.add_argument("recording_ids", nargs="+")
    parser.add_argument("--scenes", action="store_true", help="only print the scenes each recording would get")
    parser.add_argument(
        "--narratives", action="store_true", help="only write again the scenes with speech and the summaries above them"
    )
    args = parser.parse_args()

    with db.connect() as conn:
        for recording_id in args.recording_ids:
            if args.scenes:
                print_scenes(conn, recording_id)
                continue

            if args.narratives:
                print(recording_id, rewrite_narratives(conn, recording_id), "scenes rewritten")
                continue

            counts = build_after_captions(conn, recording_id)
            print(recording_id, "  ".join(f"{counts.get(kind, 0)} {kind}" for kind in KINDS))

        usd = sum(db.step_cost(conn, step) for step in ("embed", "scene-narrative", "scene-things"))

    print(f"Total spent on summaries and embedding so far: ${usd:.5f}.")

    return 0


if __name__ == "__main__":
    sys.exit(main())
