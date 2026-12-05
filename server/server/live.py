"""Goals checked live: each photo from the glasses is looked at as it arrives, and a goal that applies right now
becomes a short nudge on the glasses display."""

from pathlib import Path

from pydantic import BaseModel, Field

from server import db
from server.ingest.captions import image_link
from server.shared import llm
from server.shared.config import CAPTION_MODEL, SUMMARY_MODEL

WINDOW_SECONDS = 60
COOLDOWN_SECONDS = 600

LOOK_INSTRUCTIONS = """\
You are looking at one photo from a camera worn on someone's glasses, taken just now. Say in one sentence where they
are and what they are doing, and list the things in view."""

CHECK_INSTRUCTIONS = """\
You watch what someone's camera glasses see, right now, and help them with their goals, given in their own words.
You get what each photo of the last minute showed, oldest first.

Decide whether this moment calls for a nudge on the small display in their glasses for one of the goals: a reminder
where the goal applies, or a better way to do something. Nudge only when the photos show the goal applies now, more
than one photo agrees, and the wearer can act on it now; never in the middle of something they would have to stop.
Most moments call for no nudge. A nudge is at most three short lines of about 20 characters, calling the wearer
"you"."""


class Look(BaseModel):
    summary: str = Field(description="One sentence on where the wearer is and what they are doing")
    things: list[str] = Field(description="The things in view, a few words each")


class Nudge(BaseModel):
    goal: int | None = Field(description="The number of the goal to nudge about, or null for no nudge")
    lines: list[str] = Field(description="Up to three short lines for the display; empty for no nudge")


def look(conn, path: Path) -> Look | None:
    """Describe one photo briefly, the way a live check needs it."""
    response = llm.client().responses.parse(
        model=CAPTION_MODEL,
        instructions=LOOK_INSTRUCTIONS,
        input=[{"role": "user", "content": [{"type": "input_image", "image_url": image_link(path), "detail": "low"}]}],
        text_format=Look,
        reasoning={"effort": "none"},
    )
    llm.log_cost(conn, "live-look", CAPTION_MODEL, response.usage)

    return response.output_parsed


def window_text(goals: list[dict], photos: list[dict]) -> str:
    goal_lines = "\n".join(f"{number}. {goal['text']}" for number, goal in enumerate(goals, start=1))
    photo_lines = "\n".join(
        f"{photo['at'].astimezone():%H:%M:%S}: {photo['summary']} In view: {', '.join(photo['things'])}."
        for photo in photos
    )

    return f"Goals:\n{goal_lines}\n\nThe last minute:\n{photo_lines}"


def check(conn, goals: list[dict], photos: list[dict]) -> Nudge | None:
    """Ask whether any goal calls for a nudge now."""
    response = llm.client().responses.parse(
        model=SUMMARY_MODEL,
        instructions=CHECK_INSTRUCTIONS,
        input=window_text(goals, photos),
        text_format=Nudge,
        reasoning={"effort": "low"},
    )
    llm.log_cost(conn, "live-check", SUMMARY_MODEL, response.usage)

    return response.output_parsed


def nudge_for_photo(conn, path: Path) -> list[str]:
    """Look at a photo that just arrived and return the lines to show on the glasses, or none."""
    goals = db.goals_ready_to_nudge(conn, COOLDOWN_SECONDS)

    if not goals:
        return []

    llm.require_price(CAPTION_MODEL)
    llm.require_price(SUMMARY_MODEL)

    seen = look(conn, path)

    if seen is None:
        return []

    db.save_live_photo(conn, str(path), seen.summary, seen.things)
    conn.commit()

    found = check(conn, goals, db.recent_live_photos(conn, WINDOW_SECONDS))
    lines = [line.strip() for line in (found.lines if found else []) if line.strip()][:3]

    if not found or found.goal is None or not 0 < found.goal <= len(goals) or not lines:
        conn.commit()
        return []

    db.save_nudge(conn, goals[found.goal - 1]["id"], lines)
    conn.commit()

    return lines
