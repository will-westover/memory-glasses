"""The baseline the evals compare the agent with: one search and one model call, no tools."""

import time

from server.shared import llm
from server.agent.answer import Answer, answer_result
from server.agent.prompt import PLAIN_NOTES, instructions
from server.agent.reading import fact_lines
from server.shared.config import AGENT_MODEL
from server.agent.search import search_within, with_vectors
from server.agent.when import read_question

PLAIN_RESULTS = 10


def ask_plain(conn, question: str, model: str = AGENT_MODEL, recordings: list[str] | None = None) -> dict:
    """Answer a question from one search and one model call."""
    llm.require_price(model)
    started = time.monotonic()

    window, phrases, when_usd = read_question(conn, question)
    facts = search_within(conn, question, PLAIN_RESULTS, window, recordings, phrases=with_vectors(conn, phrases))

    response = llm.client().responses.parse(
        model=model,
        instructions=instructions(conn, PLAIN_NOTES, recordings),
        input=f"Question: {question}\n\nFacts:\n{fact_lines(facts)}",
        text_format=Answer,
        reasoning={"effort": "low"},
    )
    usd = llm.log_cost(conn, "rag", model, response.usage)
    seen = {fact["id"]: fact for fact in facts}

    return answer_result(response.output_parsed, seen, [], usd + when_usd, 2, started)
