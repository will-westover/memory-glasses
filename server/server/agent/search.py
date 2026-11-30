"""Find the facts that best match a question, by meaning and by keyword."""

import argparse
import sys
from datetime import datetime

from server import db
from server.shared import llm
from server.shared.config import minutes_seconds

CANDIDATES_PER_RANKING = 20

FUSION_K = 60

PER_SCENE_AND_KIND = 2

IN_RANGE_SQL = """
    (%(start)s::timestamptz is null
     or at + make_interval(secs => coalesce(end_offset_seconds, offset_seconds) - offset_seconds) >= %(start)s::timestamptz)
    and (%(end)s::timestamptz is null or at <= %(end)s::timestamptz)
    and (%(recordings)s::text[] is null or recording_id = any(%(recordings)s::text[]))
"""

BY_MEANING_SQL = f"""
    select id from fact
     where embedding is not null and {IN_RANGE_SQL}
     order by embedding <=> %(vector)s::halfvec
     limit %(limit)s
"""

BY_KEYWORD_SQL = f"""
    with words as (select replace(plainto_tsquery('english', %(text)s)::text, '&', '|')::tsquery as query)
    select id from fact, words
     where text_search @@ words.query and {IN_RANGE_SQL}
     order by ts_rank(text_search, words.query) desc
     limit %(limit)s
"""


def fuse(rankings: list[list], k: int = FUSION_K) -> list[tuple]:
    """Combine ranked lists into one by reciprocal rank fusion, best first, as (item, score)."""
    scores: dict = {}

    for ranking in rankings:
        for position, item in enumerate(ranking, start=1):
            scores[item] = scores.get(item, 0.0) + 1.0 / (k + position)

    return sorted(scores.items(), key=lambda pair: pair[1], reverse=True)


def spread(facts: list[dict], limit: int, per_group: int = PER_SCENE_AND_KIND) -> list[dict]:
    """Keep the facts in order, but one per thing or person in a scene, and at most `per_group` of each kind."""
    kept, counts = [], {}

    for fact in facts:
        if fact.get("thing_id"):
            group, most = ("thing", fact["thing_id"], fact.get("event_id")), 1
        else:
            group, most = (fact["recording_id"], fact.get("event_id"), fact["kind"]), per_group

        if counts.get(group, 0) < most:
            counts[group] = counts.get(group, 0) + 1
            kept.append(fact)

        if len(kept) == limit:
            break

    return kept


def search(
    conn,
    question: str,
    limit: int = 5,
    start: datetime | None = None,
    end: datetime | None = None,
    recordings: list[str] | None = None,
    vector: str | None = None,
) -> list[dict]:
    """Return the facts that best match a question, best first, from only the given recordings when some are named."""
    vector = vector or llm.embed(conn, [question], "embed-question")[0]
    query_params = {
        "vector": vector,
        "text": question,
        "limit": CANDIDATES_PER_RANKING,
        "start": start,
        "end": end,
        "recordings": recordings,
    }

    if start or end or recordings:
        conn.execute("set local hnsw.iterative_scan = relaxed_order")

    by_meaning = [fact_id for (fact_id,) in conn.execute(BY_MEANING_SQL, query_params)]
    by_keyword = [fact_id for (fact_id,) in conn.execute(BY_KEYWORD_SQL, query_params)]

    ranked = fuse([by_meaning, by_keyword])
    fact_by_id = {fact["id"]: fact for fact in db.facts_by_id(conn, [fact_id for fact_id, _ in ranked])}
    found = [
        {
            **fact_by_id[fact_id],
            "score": score,
            "matched": [name for name, hits in (("meaning", by_meaning), ("keyword", by_keyword)) if fact_id in hits],
        }
        for fact_id, score in ranked
        if fact_id in fact_by_id
    ]

    return spread(found, limit)


def search_within(
    conn, question: str, limit: int, window: tuple, recordings: list[str] | None = None, vector: str | None = None
) -> list[dict]:
    """Search inside the question's time window first, and everywhere only if nothing there matches."""
    start, end = window
    vector = vector or llm.embed(conn, [question], "embed-question")[0]

    if start and end:
        found = search(conn, question, limit, start, end, recordings, vector)

        if found:
            return found

    return search(conn, question, limit, recordings=recordings, vector=vector)


def print_results(results: list[dict]) -> None:
    for position, result in enumerate(results, start=1):
        matched = " + ".join(result["matched"])

        print(
            f"{position}. {result['kind']:<6} {minutes_seconds(result['offset_seconds']):>5}  [{matched}]  {result['text']}"
        )

        if result["image_path"]:
            print(f"   {result['image_path']}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Search the facts.")
    parser.add_argument("question")
    parser.add_argument("--limit", type=int, default=5)
    args = parser.parse_args()

    with db.connect() as conn:
        results = search(conn, args.question, args.limit)

    if not results:
        print("Nothing to search yet. Run the captions, transcript and facts steps first.")
        return 0

    print_results(results)

    return 0


if __name__ == "__main__":
    sys.exit(main())
