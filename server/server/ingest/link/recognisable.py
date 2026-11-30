"""Which things could be recognised again as the very same object, from their names and details."""

from pydantic import BaseModel, Field

from server.ingest.link import label
from server.shared import llm
from server.shared.config import SUMMARY_MODEL

INSTRUCTIONS = """\
Below are things someone's camera glasses saw, each with a number, a name and details. Say which could be recognised
again as the same particular object in a later photo. Leave out anything that is not a lasting object, or is too
vague to find again (bare surfaces, materials, parts, light, shadows, shapes named only by colour or outline)."""


class Distinct(BaseModel):
    numbers: list[int] = Field(description="Numbers of the things that could be recognised again as the same one")


def recognisable_things(conn, things: list[dict]) -> list[dict]:
    """Ask a text model which things could be recognised again as the very same object, and return those."""
    if not things:
        return []

    listed = "\n".join(f"{number}. {label(thing)}" for number, thing in enumerate(things, start=1))
    response = llm.client().responses.parse(
        model=SUMMARY_MODEL,
        instructions=INSTRUCTIONS,
        input=listed,
        text_format=Distinct,
        reasoning={"effort": "low"},
    )
    llm.log_cost(conn, "link-distinct", SUMMARY_MODEL, response.usage)
    chosen = set(response.output_parsed.numbers) if response.output_parsed else set()

    return [thing for number, thing in enumerate(things, start=1) if number in chosen]
