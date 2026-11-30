"""Give a recording a title and a short overview from its scenes."""

import argparse
import sys

from pydantic import BaseModel, Field

from server import db
from server.shared import llm
from server.shared.config import SUMMARY_MODEL

INSTRUCTIONS = """\
You are given the scenes of one recording from someone's camera glasses, in order.

Write, using only what is given and in your own words:
- title: a few words naming the recording as a whole, the way a person would label it.
- overview: one or two plain sentences on what the recording was about."""


class Overview(BaseModel):
    title: str = Field(description="A few words naming the whole recording")
    overview: str = Field(description="One or two sentences on what the recording was about")


def write_overview(conn, recording_id: str) -> Overview | None:
    """Write and store a recording's title and overview from its scenes."""
    scenes = [scene for scene in db.recording_scenes(conn, recording_id) if scene["summary"]]

    if not scenes:
        return None

    numbered = "\n".join(f"{number}. {scene['summary']}" for number, scene in enumerate(scenes, start=1))

    llm.require_price(SUMMARY_MODEL)
    response = llm.client().responses.parse(
        model=SUMMARY_MODEL,
        instructions=INSTRUCTIONS,
        input=numbered,
        text_format=Overview,
        reasoning={"effort": "low"},
    )
    llm.log_cost(conn, "overview", SUMMARY_MODEL, response.usage)

    written = response.output_parsed
    db.save_overview(conn, recording_id, written.title, written.overview)

    return written


def main() -> int:
    parser = argparse.ArgumentParser(description="Write the title and overview of recordings.")
    parser.add_argument(
        "recording_ids", nargs="*", help="recordings to write (default: every recording without a title)"
    )
    args = parser.parse_args()

    with db.connect() as conn:
        recording_ids = args.recording_ids or db.recordings_without_title(conn)

        for recording_id in recording_ids:
            written = write_overview(conn, recording_id)
            conn.commit()
            print(f"{recording_id}: {written.title if written else 'no scenes'}")

    return 0


if __name__ == "__main__":
    sys.exit(main())
