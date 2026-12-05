"""Group a recording's scenes into activities and its speech into conversations, and sum up each day."""

from datetime import date, datetime, timedelta

from pydantic import BaseModel, Field

from server import db
from server.shared import llm
from server.shared.config import SUMMARY_MODEL

ACTIVITY_INSTRUCTIONS = """\
You are given one recording from someone's camera glasses: its scenes in order, each with its times, a title, what
happened and who was there. "Me" is the wearer.

Group the scenes into activities: what the person was doing, the way they would describe their own day. An activity
can be one scene or many; a new one starts where what the person was doing changes, not where the view changes.
Every scene belongs to exactly one activity. Use only what is given. In titles and summaries, call the wearer "you" and name everyone else as given."""

CONVERSATION_INSTRUCTIONS = """\
You are given what was said in one recording from someone's camera glasses, as numbered passages with times. "Me" is
the wearer.

Group the passages into conversations: which passages belong to one exchange, what it was about, and who spoke. Use
only what is given. Speakers shown as a letter are not named: never write the letter; call them what the passages
show them to be, or someone, and use names when given. If nothing was said, return no conversations."""

DAY_INSTRUCTIONS = """\
You are given everything someone's camera glasses recorded on one day, as activities in order with their times.
Write a short title for the day and a few sentences on what the day consisted of, in order, saying when each part
happened. Mention only what is given; parts of the day that were not recorded are simply absent."""


class Activity(BaseModel):
    title: str = Field(description="A few words on what the person was doing")
    summary: str = Field(description="One or two sentences on what the activity involved and who was there")
    highlight: str = Field(description="The few words of the summary that carry its main point, copied exactly from it")
    scenes: list[int] = Field(description="The numbers of the scenes that make up this activity")


class Conversation(BaseModel):
    passages: list[int] = Field(description="The numbers of the passages that make up this conversation")
    title: str = Field(description="A few words naming what was talked about")
    summary: str = Field(description="One or two sentences on what was talked about and who spoke")


class Activities(BaseModel):
    activities: list[Activity]


class Conversations(BaseModel):
    conversations: list[Conversation] = Field(description="Empty if nothing was said")


class Day(BaseModel):
    title: str = Field(description="A few words naming the day")
    summary: str = Field(description="What the day consisted of, in order")


def scene_lines(scenes: list[dict]) -> str:
    return "\n".join(
        f"{number}. {scene['start'].astimezone():%H:%M:%S} to {scene['end'].astimezone():%H:%M:%S}: {scene['title']}."
        f" {scene['summary']}" + (f" People: {', '.join(scene['people'])}." if scene["people"] else "")
        for number, scene in enumerate(scenes, start=1)
    )


def passage_lines(passages: list[list[dict]]) -> str:
    return "\n".join(
        f"{number}. {passage[0]['at'].astimezone():%H:%M:%S}: "
        + " ".join(f"{line['speaker'] or 'Someone'}: {line['text']}" for line in passage)
        for number, passage in enumerate(passages, start=1)
    )


def ask(instructions: str, text: str, answer_type, step: str, conn, effort: str = "low", model: str = SUMMARY_MODEL):
    """Make one text-only structured call and log its cost."""
    llm.require_price(model)
    response = llm.client().responses.parse(
        model=model,
        instructions=instructions,
        input=text,
        text_format=answer_type,
        reasoning={"effort": effort},
    )
    llm.log_cost(conn, step, model, response.usage)

    return response.output_parsed


def save_activities(
    recording_start, scenes: list[dict], activities: list[Activity], conn, recording_id: str
) -> list[dict]:
    """Store each activity over its scenes, and return each one's id and where it starts and ends in the recording."""
    saved = []
    db.forget_activities(conn, recording_id)

    for activity in activities:
        members = [scenes[number - 1] for number in sorted(set(activity.scenes)) if 0 < number <= len(scenes)]

        if not members:
            continue

        start, end = members[0]["start"], max(scene["end"] for scene in members)
        event_id = db.save_activity(
            conn,
            recording_id,
            start,
            end,
            activity.title,
            activity.summary,
            activity.highlight if activity.highlight in activity.summary else None,
            [m["id"] for m in members],
        )
        saved.append(
            {
                "event_id": event_id,
                "offset_seconds": (start - recording_start).total_seconds(),
                "end_offset_seconds": (end - recording_start).total_seconds(),
            }
        )

    return saved


def overlap(activity: dict, start: float, end: float) -> float:
    return min(activity["end_offset_seconds"], end) - max(activity["offset_seconds"], start)


def save_conversations(
    recording_start,
    passages: list[list[dict]],
    conversations: list[Conversation],
    activities: list[dict],
    conn,
    recording_id: str,
) -> int:
    """Store each conversation under the activity it falls in, and return how many there are."""
    root = db.recording_event(conn, recording_id)
    saved = 0

    for conversation in conversations:
        members = [passages[number - 1] for number in sorted(set(conversation.passages)) if 0 < number <= len(passages)]

        if not members:
            continue

        start, end = members[0][0]["start"], max(passage[-1]["end"] for passage in members)
        around = max(activities, key=lambda activity: overlap(activity, start, end), default=None)
        parent = around["event_id"] if around and overlap(around, start, end) >= 0 else root
        db.save_conversation(
            conn,
            recording_id,
            recording_start + timedelta(seconds=start),
            recording_start + timedelta(seconds=end),
            conversation.title,
            conversation.summary,
            parent,
        )
        saved += 1

    return saved


def write_activities(conn, recording_id: str, passages: list[list[dict]]) -> date | None:
    """Store a recording's activities and conversations, and return its local day, or None if none were written."""
    scenes = db.recording_scenes(conn, recording_id)

    if not scenes:
        return None

    recording_start = db.recording_start_and_location(conn, recording_id)[0]
    grouped = ask(ACTIVITY_INSTRUCTIONS, f"Scenes:\n{scene_lines(scenes)}", Activities, "activities", conn)
    talked = (
        ask(
            CONVERSATION_INSTRUCTIONS,
            f"Said:\n{passage_lines(passages)}",
            Conversations,
            "conversations",
            conn,
        )
        if passages
        else Conversations(conversations=[])
    )

    if grouped is None:
        return None

    activities = save_activities(recording_start, scenes, grouped.activities, conn, recording_id)
    save_conversations(
        recording_start, passages, talked.conversations if talked else [], activities, conn, recording_id
    )

    return recording_start.astimezone().date()


def write_day(conn, day) -> None:
    """Rewrite the summary of one local day from all of its activities."""
    start = datetime.combine(day, datetime.min.time()).astimezone()
    activities = db.day_activities(conn, start, start + timedelta(days=1))

    if not activities:
        return

    lines = "\n".join(
        f"- {item['start'].astimezone():%H:%M} to {item['end'].astimezone():%H:%M}: {item['title']}. {item['summary']}"
        for item in activities
    )
    written = ask(DAY_INSTRUCTIONS, f"{day:%A %d %B %Y}\n{lines}", Day, "day", conn)

    if written is None:
        return

    first, last = activities[0], activities[-1]
    recordings = list({item["recording_id"] for item in activities})
    db.save_day(conn, day, first["start"], last["end"], written.title, written.summary, recordings)
