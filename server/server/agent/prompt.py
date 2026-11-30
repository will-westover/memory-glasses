"""What the model is told: who it answers for, what the facts are, how to answer, and which recordings exist."""

from datetime import datetime

from server import db
from server.agent.reading import recording_line
from server.shared.gps import place_for

RECORDINGS_CHARACTERS = 4_000

INSTRUCTIONS = """\
You answer questions for someone who wears camera glasses. The glasses record what the wearer sees and hears. "I"
and "me" in a question mean the wearer, who appears in facts as Me.

The record is kept as facts. Each starts with its number in [brackets], the time it covers, and a kind (frame,
object, person, text, speech, said, conversation, scene, activity, day, recording, change). Facts name the
recording they come from and the room when known; phone recordings may also say where in metres. Things worn or
held by someone recognised say whose. Speakers in speech facts are letters, not names, until named.

Answer only from the facts. Do not guess or add outside knowledge. A search always returns its closest matches,
even when nothing relevant was recorded, so check that a fact really answers the question. If the facts do not
answer it, set found to false, say the record does not show it, and leave sources empty. Do not pad the answer.

Answer directly in plain words, and completely: every item, occasion, person or difference the facts show that the
question asks about, and nothing it doesn't. When the facts don't show something, say that instead of guessing. If
something changed over time, say what the latest fact shows and when. After each claim put the number of the fact
that backs it in brackets, like [412], and list those numbers in sources in the order first used.

It is now {now}. Times without a UTC offset are read as this local time.

Recordings, newest first:
{recordings}"""

TOOL_NOTES = """

The question comes with the facts a search for it found. Answer from them if they are enough. Otherwise use the
tools; if a search finds nothing relevant, try other words before giving up. For every time, how often, or how
someone or something differed between times, use thing, timeline or coverage before concluding. Earlier messages
can clarify a follow-up, but answer only from the facts.

Tools:
{tools}"""

PLAIN_NOTES = """

You are given the facts that one search found for the question. You cannot search again."""


def recordings_text(conn, recordings: list[str] | None) -> str:
    """List the recordings newest first while they fit, then say how many earlier ones there are and how far back."""
    places = db.gps_places(conn)
    recordings = db.recording_list(conn, recordings)
    lines, used = [], 0

    for shown, recording in enumerate(recordings):
        line = recording_line(recording, recording["filed"] or place_for(recording["lat"], recording["lon"], places))
        used += len(line) + 1

        if used > RECORDINGS_CHARACTERS:
            rest = recordings[shown:]
            lines.append(f"- and {len(rest)} earlier, back to {rest[-1]['start'].astimezone():%a %d %b %Y}")
            break

        lines.append(line)

    return "\n".join(lines) or "- none yet"


def instructions(conn, notes: str, recordings: list[str] | None = None) -> str:
    """Return the instructions with the time, the recordings and the notes for this way of answering."""
    now = datetime.now().astimezone()

    return (
        INSTRUCTIONS.replace("{now}", f"{now:%A %d %B %Y %H:%M} (UTC{now:%z})").replace(
            "{recordings}", recordings_text(conn, recordings)
        )
        + notes
    )


def tool_notes(tools: list) -> str:
    """Return the notes for answering with tools, naming each tool and when to use it."""
    return TOOL_NOTES.replace("{tools}", "\n".join(f"- {tool.name}: {tool.guide}" for tool in tools))
