"""The answer the model gives, and the result handed back with its checked sources."""

import time
from typing import Literal

from pydantic import BaseModel, Field

from server.agent.citations import renumber


class Answer(BaseModel):
    answer: str = Field(description="The answer in plain words")
    found: bool = Field(
        description="True if the facts answer the question or part of it, false only if nothing relevant was found"
    )
    highlight: int | None = Field(
        description="Number of the one fact whose photo or words best show the answer, or null if none stands out"
    )
    layout: Literal["quote", "people", "place", "text"] = Field(
        description="quote if the answer is what someone said; people if it is about who was there; place if it is "
        "about where; text otherwise"
    )
    follow_ups: list[str] = Field(
        description="Two or three short questions to ask next, in your own words; other ways to look if found is false"
    )


NO_ANSWER = Answer(answer="The model gave no answer.", found=False, highlight=None, layout="text", follow_ups=[])


def answer_result(answer: Answer | None, seen: dict, calls: list, usd: float, model_calls: int, started: float) -> dict:
    """Bundle an answer with its checked sources and what it took to get."""
    answer = answer or NO_ANSWER
    text, kept = renumber(answer.answer, [], seen)

    return {
        "answer": text,
        "found": answer.found,
        "sources": [seen[fact_id] for fact_id in kept],
        "shown": list(seen.values()),
        "calls": calls,
        "model_calls": model_calls,
        "usd": usd,
        "seconds": time.monotonic() - started,
    }
