"""Match things by position: a thing with a spot on the room map is matched, by one text call, to an earlier thing of
the same kind within NEIGHBOUR_METRES of it."""

from pydantic import BaseModel, Field

from server import db
from server.ingest.link import label
from server.shared import llm
from server.shared.config import NEIGHBOUR_METRES, SUMMARY_MODEL

INSTRUCTIONS = """\
Each new thing below was seen within a short distance of the earlier things listed under it, in the same room map.
Say which earlier thing, if any, is the same kind of object with nothing in the details that conflicts. If none is,
or more than one could be, say none."""

LETTERS = "abcdefghijklmnopqrstuvwxyz"


class SpotPick(BaseModel):
    number: int = Field(description="The number of the new thing")
    letter: str | None = Field(description="The letter of the earlier thing that is the same kind of object, or null")


class SpotPicks(BaseModel):
    picks: list[SpotPick]


def nearby_matches(conn, things: list[dict]) -> dict[int, tuple[int, str]]:
    """Match each thing with a spot to an earlier thing of its kind close by; return {thing: (earlier thing, reason)}."""
    near = [(thing, close) for thing in things if (close := db.close_things(conn, thing["id"], NEIGHBOUR_METRES, True))]

    if not near:
        return {}

    listed = "\n\n".join(
        f"{number}. {label(thing)}\n"
        + "\n".join(
            f"  {letter}) {label(other)}, {other['metres']:.1f} m away" for letter, other in zip(LETTERS, close)
        )
        for number, (thing, close) in enumerate(near, start=1)
    )
    response = llm.client().responses.parse(
        model=SUMMARY_MODEL,
        instructions=INSTRUCTIONS,
        input=listed,
        text_format=SpotPicks,
        reasoning={"effort": "low"},
    )
    llm.log_cost(conn, "link-spot", SUMMARY_MODEL, response.usage)
    found = {}

    for pick in response.output_parsed.picks if response.output_parsed else []:
        if not pick.letter or not 0 < pick.number <= len(near):
            continue

        thing, close = near[pick.number - 1]
        index = LETTERS.find(pick.letter.strip().lower()[:1])

        if 0 <= index < len(close):
            reason = f"Same kind of thing, {close[index]['metres']:.1f} m from where it was"
            found[thing["id"]] = (close[index]["id"], reason)

    return found
