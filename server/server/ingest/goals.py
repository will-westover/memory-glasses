"""Find the moments in a recording where each of the wearer's goals mattered, and whether it was kept.

uv run python -m server.ingest.goals                         every goal over every recording
uv run python -m server.ingest.goals <recording id>...       every goal over these recordings
uv run python -m server.ingest.goals --goal <goal id>        one goal over every recording
"""

import argparse
import sys
from datetime import timedelta

from pydantic import BaseModel, Field

from server import db
from server.ingest.activities import ask
from server.shared.config import GOAL_MODEL
from server.ingest.facts import recording_place_name
from server.ingest.scenes import group_passages

INSTRUCTIONS = """\
You are given someone's goals, in their own words, and one recording from their camera glasses: where it was, and a
numbered timeline of its scenes, with the things seen in each, and of what was said. "Me" is the wearer.

For each goal, find the moments in this recording where it matters: where it applies, where the wearer kept to it,
and where they did not. The glasses take a photo every few seconds, so most actions are never seen directly: judge
whether the goal was kept the way a person looking at these photos would, from what was seen and said, including the
things seen. What the goal asks for being right there at the time points to it being kept, unless something points
otherwise. Leave it open only when nothing points either way.

For each moment, write one short sentence to the wearer, calling them "you": what was seen or said there, in
concrete words, and what the goal asks of them there, such as a reminder or a better way to do or say it. Don't just
repeat the goal. Include a moment only where what is given shows the goal comes into play for the wearer: where it asks
something of them there, or where they kept to it or broke it in a way worth knowing. A goal to avoid something comes
into play only where that thing happened or nearly did. Use only what is given, never mention the numbers, and return
no moments for a goal this recording has nothing to do with."""


class GoalMoment(BaseModel):
    goal: int = Field(description="The number of the goal")
    entries: list[int] = Field(description="The numbers of the timeline entries where it mattered")
    evidence: str = Field(description="What was seen or said that shows whether the goal was kept, or nothing")
    kept: bool | None = Field(
        description="True if the evidence suggests the wearer did what the goal asks, including what it asks for being"
        " right there; false if it suggests they did not; null if the goal only asks to be reminded or the evidence"
        " points neither way"
    )
    note: str = Field(description="One short sentence to the wearer, under 15 words")


class GoalMoments(BaseModel):
    moments: list[GoalMoment] = Field(description="Empty if no goal matters in this recording")


def timeline(conn, recording_id: str) -> list[dict]:
    """Return a recording's scenes and passages of speech in time order, each with its start, end and text."""
    recording_start = db.recording_start_and_location(conn, recording_id)[0]
    things = db.scene_things(conn, recording_id)

    scenes = [
        {
            "start": scene["start"],
            "end": scene["end"],
            "text": f"Scene: {scene['title']}. {scene['summary']}"
            + (f" People: {', '.join(scene['people'])}." if scene["people"] else "")
            + (f" Seen: {', '.join(things[scene['id']])}." if things.get(scene["id"]) else ""),
        }
        for scene in db.recording_scenes(conn, recording_id)
    ]
    said = [
        {
            "start": passage[0]["at"],
            "end": recording_start + timedelta(seconds=passage[-1]["end"]),
            "text": "Said: " + " ".join(f"{line['speaker'] or 'Someone'}: {line['text']}" for line in passage),
        }
        for passage in group_passages(db.transcript_lines(conn, recording_id))
    ]

    return sorted(scenes + said, key=lambda entry: entry["start"])


def goal_text(goals: list[dict], place: str | None, entries: list[dict]) -> str:
    goal_lines = "\n".join(f"{number}. {goal['text']}" for number, goal in enumerate(goals, start=1))
    entry_lines = "\n".join(
        f"{number}. {entry['start'].astimezone():%H:%M:%S} to {entry['end'].astimezone():%H:%M:%S}: {entry['text']}"
        for number, entry in enumerate(entries, start=1)
    )
    day = entries[0]["start"].astimezone()

    return f"Goals:\n{goal_lines}\n\nRecording on {day:%A %d %B %Y}, at {place or 'an unknown place'}.\n{entry_lines}"


def moment_rows(goals: list[dict], entries: list[dict], found: list[GoalMoment]) -> list[dict]:
    """Turn the model's moments into rows: each goal's id, the start and end of its entries, and the note."""
    rows = []

    for moment in found:
        members = [entries[number - 1] for number in set(moment.entries) if 0 < number <= len(entries)]

        if not 0 < moment.goal <= len(goals) or not members or not moment.note.strip():
            continue

        rows.append(
            {
                "goal": goals[moment.goal - 1]["id"],
                "start": min(entry["start"] for entry in members),
                "end": max(entry["end"] for entry in members),
                "kept": moment.kept,
                "note": moment.note.strip(),
            }
        )

    return rows


def check_goals(conn, recording_id: str, goal_ids: list[int] | None = None) -> int:
    """Find where the goals (all, or the given ones) mattered in one recording, replacing what was found before."""
    goals = [goal for goal in db.goals(conn, goal_ids) if goal["on"]]

    if not goals:
        return 0

    entries = timeline(conn, recording_id)
    rows = []

    if entries:
        _, lat, lon = db.recording_start_and_location(conn, recording_id)
        place = recording_place_name(conn, recording_id, lat, lon)
        found = ask(INSTRUCTIONS, goal_text(goals, place, entries), GoalMoments, "goals", conn, "medium", GOAL_MODEL)
        rows = moment_rows(goals, entries, found.moments if found else [])

    db.save_goal_moments(conn, recording_id, [goal["id"] for goal in goals], rows)

    return len(rows)


def check_everywhere(conn, goal_ids: list[int] | None = None, recording_ids: list[str] | None = None) -> int:
    """Check goals over many recordings, committing after each, then mark the goals checked; return moments found."""
    found = 0

    for recording_id in recording_ids or db.recordings_oldest_first(conn):
        found += check_goals(conn, recording_id, goal_ids)
        conn.commit()

    db.mark_goals_checked(conn, goal_ids or [goal["id"] for goal in db.goals(conn)])
    conn.commit()

    return found


def main() -> int:
    parser = argparse.ArgumentParser(description="Find where each goal mattered in recordings.")
    parser.add_argument("recording_ids", nargs="*")
    parser.add_argument("--goal", type=int, action="append", help="only this goal; can be given more than once")
    args = parser.parse_args()

    with db.connect() as conn:
        found = check_everywhere(conn, args.goal, args.recording_ids or None)
        usd = db.step_cost(conn, "goals")

    print(f"{found} moments found. Total spent on goal checks so far: ${usd:.5f}.")

    return 0


if __name__ == "__main__":
    sys.exit(main())
