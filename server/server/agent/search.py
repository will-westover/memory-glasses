"""Find the facts that best match a question, by meaning and by keyword."""

import argparse
import sys
from datetime import datetime

from server import db
from server.db.facts import IN_RECORDINGS
from server.shared import llm
from server.shared.config import minutes_seconds

CANDIDATES_PER_RANKING = 20

FUSION_K = 60

PER_SCENE_AND_KIND = 2

ALIKE = 0.92

PHRASE_WEIGHT = 0.5

IN_RANGE_SQL = f"""
    (%(start)s::timestamptz is null
     or at + make_interval(secs => coalesce(end_offset_seconds, offset_seconds) - offset_seconds) >= %(start)s::timestamptz)
    and (%(end)s::timestamptz is null or at <= %(end)s::timestamptz)
    and {IN_RECORDINGS}
"""

BY_MEANING_SQL = f"""
    with asked as materialized (
        select n, vector::halfvec as vector from unnest(%(vectors)s::text[]) with ordinality as given (vector, n)
    )
    select asked.n, found.id from asked
     cross join lateral (
        select id, embedding <=> asked.vector as distance from fact
         where embedding is not null and {IN_RANGE_SQL}
         order by distance
         limit %(limit)s
     ) found
     order by asked.n, found.distance
"""

BY_KEYWORD_SQL = f"""
    select asked.n, found.id from unnest(%(texts)s::text[]) with ordinality as asked (text, n)
     cross join lateral (
        select id, ts_rank(text_search, words.query) as score
          from fact, (select replace(plainto_tsquery('english', asked.text)::text, '&', '|')::tsquery as query) words
         where text_search @@ words.query and {IN_RANGE_SQL}
         order by score desc
         limit %(limit)s
     ) found
     order by asked.n, found.score desc
"""

ALIKE_SQL = """
    select a.id, b.id from fact a
      join fact b on b.event_id = a.event_id and b.kind = a.kind and b.id <> a.id
     where a.id = any(%(ids)s) and b.id = any(%(ids)s) and a.thing_id is not null and b.thing_id is not null
       and 1 - (a.embedding <=> b.embedding) >= %(alike)s
"""


def fuse(rankings: list[list], k: int = FUSION_K, weights: list[float] | None = None) -> list[tuple]:
    """Combine ranked lists into one by reciprocal rank fusion, best first, as (item, score)."""
    scores: dict = {}

    for ranking, weight in zip(rankings, weights or [1.0] * len(rankings)):
        for position, item in enumerate(ranking, start=1):
            scores[item] = scores.get(item, 0.0) + weight / (k + position)

    return sorted(scores.items(), key=lambda pair: pair[1], reverse=True)


def alike_pairs(conn, fact_ids: list[int]) -> set[tuple]:
    """Return the pairs of these facts that describe things in one scene in nearly the same words."""
    return set(conn.execute(ALIKE_SQL, {"ids": fact_ids, "alike": ALIKE}).fetchall())


def spread(
    facts: list[dict], limit: int, per_group: int = PER_SCENE_AND_KIND, alike: set[tuple] = frozenset()
) -> list[dict]:
    """Keep the facts in order, but one per thing or person in a scene, at most `per_group` of each kind, and none
    nearly the same as one already kept."""
    kept, counts = [], {}

    for fact in facts:
        if any((earlier["id"], fact["id"]) in alike for earlier in kept):
            continue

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


def rankings(rows, count: int) -> list[list[int]]:
    """Split (query number, fact id) rows, already in order, into one ranking per query."""
    ranked: list[list[int]] = [[] for _ in range(count)]

    for number, fact_id in rows:
        ranked[number - 1].append(fact_id)

    return ranked


def with_vectors(conn, phrases: list[str]) -> list[tuple[str, str]]:
    """Return each phrase with its embedding, embedded in one call."""
    return list(zip(phrases, llm.embed(conn, phrases, "embed-question"))) if phrases else []


def search(
    conn,
    question: str,
    limit: int = 5,
    start: datetime | None = None,
    end: datetime | None = None,
    recordings: list[str] | None = None,
    vector: str | None = None,
    phrases: list[tuple[str, str]] = (),
) -> list[dict]:
    """Return the facts that best match a question, and any phrases written for it, best first, from only the given
    recordings when some are named."""
    vector = vector or llm.embed(conn, [question], "embed-question")[0]
    in_range = {"limit": CANDIDATES_PER_RANKING, "start": start, "end": end, "recordings": recordings}

    if start or end or recordings:
        conn.execute("set local hnsw.iterative_scan = relaxed_order")

    texts, vectors = zip(*[(question, vector), *phrases])
    by_meaning = rankings(conn.execute(BY_MEANING_SQL, {**in_range, "vectors": list(vectors)}), len(texts))
    by_keyword = rankings(conn.execute(BY_KEYWORD_SQL, {**in_range, "texts": list(texts)}), len(texts))

    weights = [1.0] + [PHRASE_WEIGHT] * len(phrases)
    ranked = fuse(by_meaning + by_keyword, weights=weights + weights)
    fact_by_id = {fact["id"]: fact for fact in db.facts_by_id(conn, [fact_id for fact_id, _ in ranked])}
    meaning_ids = {fact_id for ranking in by_meaning for fact_id in ranking}
    keyword_ids = {fact_id for ranking in by_keyword for fact_id in ranking}
    found = [
        {
            **fact_by_id[fact_id],
            "score": score,
            "matched": [name for name, hits in (("meaning", meaning_ids), ("keyword", keyword_ids)) if fact_id in hits],
        }
        for fact_id, score in ranked
        if fact_id in fact_by_id
    ]

    return spread(found, limit, alike=alike_pairs(conn, [fact["id"] for fact in found]))


def search_within(
    conn,
    question: str,
    limit: int,
    window: tuple,
    recordings: list[str] | None = None,
    vector: str | None = None,
    phrases: list[tuple[str, str]] = (),
) -> list[dict]:
    """Search inside the question's time window first, and everywhere only if nothing there matches."""
    start, end = window
    vector = vector or llm.embed(conn, [question], "embed-question")[0]

    if start and end:
        found = search(conn, question, limit, start, end, recordings, vector, phrases)

        if found:
            return found

    return search(conn, question, limit, recordings=recordings, vector=vector, phrases=phrases)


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
