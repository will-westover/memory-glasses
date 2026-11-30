"""What changed about things seen again: where each is now and how it looks, compared with the last time it was seen."""

from pydantic import BaseModel, Field

from server import db
from server.shared import llm
from server.shared.config import SUMMARY_MODEL

INSTRUCTIONS = """\
Below are things someone's camera glasses saw again at the same place. For each you get how it was last time and how
it is now. Most will not have changed: leave those out.

Count a real change only when the thing clearly moved to a different surface or its state clearly changed. Ignore
shifts in the camera's viewpoint, and ignore when the same place or look is just worded differently. When in doubt,
leave it out. Write one short sentence for each real change, naming the thing and when it was last seen.
"""


class Change(BaseModel):
    number: int = Field(description="The number of the thing that changed")
    text: str = Field(description="One short sentence on what changed since it was last seen")
    certain: bool = Field(description="True only if the before and now descriptions leave no doubt it really changed")


class Changes(BaseModel):
    changes: list[Change]


def described(sighting: dict) -> str:
    """Return one sighting as the model reads it."""
    room = f"in the {sighting['room']}, " if sighting["room"] else ""

    where, details = sighting["where"] or "somewhere", sighting["details"] or "no details"

    return f"{sighting['at'].astimezone():%A %d %B %H:%M}: {room}{where}; {details}"


def write_changes(conn, recording_id: str) -> int:
    """Compare each thing seen again in a recording with the last time it was seen, store what changed as facts, and
    return how many changes there were."""
    pairs = db.seen_again(conn, recording_id)
    found = []

    if pairs:
        llm.require_price(SUMMARY_MODEL)
        listed = "\n\n".join(
            f"{number}. {now['name']}\nBefore, {described(before)}\nNow, {described(now)}"
            for number, (now, before) in enumerate(pairs, start=1)
        )
        response = llm.client().responses.parse(
            model=SUMMARY_MODEL,
            instructions=INSTRUCTIONS,
            input=listed,
            text_format=Changes,
            reasoning={"effort": "medium"},
        )
        llm.log_cost(conn, "changes", SUMMARY_MODEL, response.usage)
        answered = response.output_parsed.changes if response.output_parsed else []
        found = [change for change in answered if change.certain and 0 < change.number <= len(pairs)]

    facts = [
        {
            "at": pairs[change.number - 1][0]["at"],
            "offset_seconds": pairs[change.number - 1][0]["offset_seconds"],
            "end_offset_seconds": pairs[change.number - 1][0]["offset_seconds"],
            "text": change.text,
            "frame_ids": [pairs[change.number - 1][0]["frame_id"]],
            "thing_id": pairs[change.number - 1][0]["thing_id"],
        }
        for change in found
    ]
    vectors = llm.embed(conn, [fact["text"] for fact in facts], "embed") if facts else []
    db.add_facts(conn, recording_id, "change", facts, vectors)
    conn.commit()

    return len(facts)
