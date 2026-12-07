"""Goals checked live: each photo from the glasses and each thing said is looked at as it arrives, and a goal that
applies right now becomes a short nudge on the glasses display."""

import asyncio
import base64
from pathlib import Path

from fastapi import WebSocket
from pydantic import BaseModel, Field
from starlette.concurrency import run_in_threadpool

from server import db
from server.ingest.captions import image_link
from server.shared import llm
from server.shared.config import CAPTION_MODEL, SUMMARY_MODEL, TRANSCRIBE_MODEL

WINDOW_SECONDS = 60
COOLDOWN_SECONDS = 600
LISTEN_RATE = 24_000
PAUSE_MS = 500

LOOK_INSTRUCTIONS = """\
You are looking at one photo from a camera worn on someone's glasses, taken just now. Say in one sentence where they
are and what they are doing, and list the things in view."""

CHECK_INSTRUCTIONS = """\
You watch and listen to what someone's camera glasses pick up, right now, and help them with their goals, given in
their own words. You get what each photo of the last minute showed and what was said, oldest first. Most of what was
said is the wearer talking.

Decide whether this moment calls for a nudge on the small display in their glasses for one of the goals: a reminder
where the goal applies, or a better way to say or do something. Nudge only when what was seen or said shows the goal
applies now and the wearer can act on it now. For photos, more than one should agree; one clear thing said is enough.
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


def window_text(goals: list[dict], photos: list[dict], speech: list[dict]) -> str:
    goal_lines = "\n".join(f"{number}. {goal['text']}" for number, goal in enumerate(goals, start=1))
    moments = [(photo["at"], f"Seen: {photo['summary']} In view: {', '.join(photo['things'])}.") for photo in photos]
    moments += [(said["at"], f"Said: “{said['text']}”") for said in speech]
    moment_lines = "\n".join(f"{at.astimezone():%H:%M:%S}: {line}" for at, line in sorted(moments, key=lambda m: m[0]))

    return f"Goals:\n{goal_lines}\n\nThe last minute:\n{moment_lines}"


def check(conn, goals: list[dict]) -> list[str]:
    """Ask whether any goal calls for a nudge now, and return the lines to show, or none."""
    photos = db.recent_live_photos(conn, WINDOW_SECONDS)
    speech = db.recent_live_speech(conn, WINDOW_SECONDS)
    response = llm.client().responses.parse(
        model=SUMMARY_MODEL,
        instructions=CHECK_INSTRUCTIONS,
        input=window_text(goals, photos, speech),
        text_format=Nudge,
        reasoning={"effort": "low"},
    )
    llm.log_cost(conn, "live-check", SUMMARY_MODEL, response.usage)

    found = response.output_parsed
    lines = [line.strip() for line in (found.lines if found else []) if line.strip()][:3]

    if not found or found.goal is None or not 0 < found.goal <= len(goals) or not lines:
        conn.commit()
        return []

    db.save_nudge(conn, goals[found.goal - 1]["id"], lines)
    conn.commit()

    return lines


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

    return check(conn, goals)


def nudge_for_speech(said: str) -> list[str]:
    """Keep something just said and return the lines to show on the glasses, or none."""
    with db.pool().connection() as conn:
        db.save_live_speech(conn, said)
        conn.commit()

        goals = db.goals_ready_to_nudge(conn, COOLDOWN_SECONDS)

        return check(conn, goals) if goals else []


def log_listening(seconds: float) -> None:
    with db.pool().connection() as conn:
        llm.log_cost(conn, "live-hear", TRANSCRIBE_MODEL, None, request={"seconds": round(seconds, 2)}, seconds=seconds)
        conn.commit()


async def listen(socket: WebSocket) -> None:
    """Stream what the phone hears to live transcription, and send back a nudge when something said calls for one."""
    llm.require_price(TRANSCRIBE_MODEL)
    llm.require_price(SUMMARY_MODEL)

    streamed = 0
    audio_input = {
        "format": {"type": "audio/pcm", "rate": LISTEN_RATE},
        "transcription": {"model": TRANSCRIBE_MODEL},
        "turn_detection": {"type": "server_vad", "silence_duration_ms": PAUSE_MS},
    }

    async with llm.async_client().realtime.connect(extra_query={"intent": "transcription"}) as openai:
        await openai.session.update(session={"type": "transcription", "audio": {"input": audio_input}})

        async def forward() -> None:
            nonlocal streamed

            try:
                while True:
                    pcm = await socket.receive_bytes()
                    streamed += len(pcm)
                    await openai.input_audio_buffer.append(audio=base64.b64encode(pcm).decode())
            finally:
                await openai.close()

        forwarding = asyncio.create_task(forward())

        try:
            async for event in openai:
                if (
                    event.type != "conversation.item.input_audio_transcription.completed"
                    or not event.transcript.strip()
                ):
                    continue

                lines = await run_in_threadpool(nudge_for_speech, event.transcript.strip())

                if lines:
                    await socket.send_json({"nudge": lines})
        finally:
            forwarding.cancel()
            await run_in_threadpool(log_listening, streamed / 2 / LISTEN_RATE)
