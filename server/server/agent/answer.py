"""The answer the model gives, and the result handed back with its checked sources."""

import time
from typing import Literal

from pydantic import BaseModel, Field

from server.agent.citations import renumber


class NextStep(BaseModel):
    label: str = Field(description="A few words naming another way to look")
    question: str = Field(description="The full question to ask instead")


class Answer(BaseModel):
    answer: str = Field(
        description="The answer in plain words, with [fact number] after each claim"
    )
    found: bool = Field(description="True if the facts answer the question, false if they do not")
    sources: list[int] = Field(description="Numbers of the facts the answer rests on, in the order first used")
    highlight: int | None = Field(
        description="Number of the one fact whose photo or words best show the answer, or null if none stands out"
    )
    highlight_reason: str | None = Field(description="Why that fact, in a few words, or null")
    layout: Literal["photo", "quote", "people", "place", "timeline", "text"] = Field(
        description="photo if one picture shows it; quote if it is what someone said; people if about who was "
        "there; place if about where; timeline if about a stretch of time or sequence; text otherwise"
    )
    follow_ups: list[str] = Field(description="Two or three short follow-up questions in your own words")
    next_steps: list[NextStep] = Field(
        description="Two or three other ways to look when found is false; empty when found is true"
    )


NO_ANSWER = Answer(
    answer="The model gave no answer.",
    found=False,
    sources=[],
    highlight=None,
    highlight_reason=None,
    layout="text",
    follow_ups=[],
    next_steps=[],
)


def answer_result(answer: Answer | None, seen: dict, calls: list, usd: float, model_calls: int, started: float) -> dict:
    """Bundle an answer with its checked sources and what it took to get."""
    answer = answer or NO_ANSWER
    text, kept = renumber(answer.answer, answer.sources, seen)

    return {
        "answer": text,
        "found": answer.found,
        "sources": [seen[fact_id] for fact_id in kept],
        "highlight": kept.index(answer.highlight) if answer.highlight in kept else None,
        "highlight_reason": answer.highlight_reason if answer.highlight in kept else None,
        "layout": answer.layout,
        "follow_ups": answer.follow_ups,
        "next_steps": [step.model_dump() for step in answer.next_steps] if not answer.found else [],
        "shown": list(seen.values()),
        "calls": calls,
        "model_calls": model_calls,
        "usd": usd,
        "seconds": time.monotonic() - started,
    }
