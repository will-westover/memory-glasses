"""Ask the test questions, have a judge model grade the answers in batches, and report scores and cost."""

import argparse
import json
import math
import pathlib
import random
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from datetime import datetime
from functools import partial
from typing import Literal

import psycopg
from pydantic import BaseModel, Field

from server import db
from server.shared import llm, storage

from server.agent import ask_agent, ask_plain
from server.agent.reading import fact_line
from server.agent.search import search_within, with_vectors
from server.agent.tools import SEARCH_RESULTS
from server.agent.when import read_question
from server.shared.config import AGENT_MODEL, DATA_DIR, JUDGE_MODEL, SERVER_DIR

QUESTION_FILES = (SERVER_DIR / "evals" / "questions.json", DATA_DIR / "evals" / "questions.json")
RUNS_DIR = DATA_DIR / "evals" / "runs"

MODES = {"agent": ask_agent, "plain": ask_plain, "no-nearby": partial(ask_agent, use_nearby=False)}
BOTH_MODES = ("agent", "plain")
PARALLEL = 64
JUDGE_PARALLEL = 16
GRADE_BATCH = 10
VERDICT_POINTS = {"correct": 1.0, "partial": 0.5, "wrong": 0.0}
UNCLEAR = "unclear"
SETS = ("dev", "test", "all")
NOT_RECORDED = "NOT RECORDED"

JUDGE_CRITERIA = f"""\
reason: first, a short critique: which claims in the answer match the reference and which don't, and whether each
is backed by the cited fact its [n] marker points to.

verdict:
- correct: the answer gives the main point of the reference and every part the question asks for, and contradicts
  none of it. Extra true detail and different wording are fine.
- partial: the main point is right, but a part the question asks for is missing or wrong.
- wrong: the main point is missing, wrong, or contradicts the reference.
- unclear: you cannot tell whether the answer matches the reference.
When the reference is {NOT_RECORDED}, nothing in the record answers the question. Then the answer is correct if it
says the record does not show this, even if it adds related things the record does show, and wrong if it answers
the question as if it were recorded.
An answer marked not found is graded by what it says: if it still gives the reference answer, it can be correct.

supported: true if every claim in the answer is backed by the cited facts. A claim reasoned from cited facts and
said to be an inference is backed if the reasoning holds. An answer that only says the record does not show
something is supported. An answer that makes claims with no cited facts is not."""

JUDGE_INSTRUCTIONS = f"""\
You grade one answer from an assistant that answers questions about what a person's camera glasses recorded.
You are given the question, a reference answer, the assistant's answer, and the facts it cited, numbered to match
the [n] markers in the answer, each with its time.

{JUDGE_CRITERIA}"""

BATCH_INSTRUCTIONS = f"""\
You grade several numbered answers from an assistant that answers questions about what a person's camera glasses
recorded. Each has its question, a reference answer, the assistant's answer, and the facts it cited, numbered to
match the [n] markers in that answer, each with its time. Grade each one on its own, by its own reference and cited
facts, and return one grade per number.

{JUDGE_CRITERIA}"""


@dataclass(frozen=True)
class Judge:
    """How answers are graded: the model, its reasoning effort, and how many answers one call grades."""

    model: str = JUDGE_MODEL
    effort: str = "low"
    batch: int = GRADE_BATCH


STRICT_JUDGE = Judge(JUDGE_MODEL, "medium", 1)


class Grade(BaseModel):
    reason: str = Field(
        description="A short critique: which claims match the reference, which don't, and whether each is backed "
        "by a cited fact"
    )
    verdict: Literal["correct", "partial", "wrong", "unclear"]
    supported: bool = Field(description="True if every claim in the answer is backed by the cited facts")


class NumberedGrade(Grade):
    number: int = Field(description="The number of the answer this grades")


class Grades(BaseModel):
    grades: list[NumberedGrade]


def load_questions() -> list[dict]:
    """Return the test questions from every question file that exists, each with the recordings its file is about."""
    questions = []

    for path in QUESTION_FILES:
        if storage.local_copy(path) is None:
            continue

        loaded = json.loads(path.read_text())
        listed = loaded if isinstance(loaded, list) else loaded["questions"]
        recordings = None if isinstance(loaded, list) else loaded.get("moments")

        questions += [{"kind": "other", "set": "dev", "moments": recordings, **question} for question in listed]

    return questions


def mentions_evidence(evidence: list[str], shown: list[dict]) -> bool:
    """Return whether any fact the model was shown contains one of the evidence phrases."""
    texts = [fact["text"].lower() for fact in shown]

    return any(phrase.lower() in text for phrase in evidence for text in texts)


def found_photo(conn, photos: list[str], shown: list[dict]) -> bool:
    """Return whether any fact the model was shown is, or covers, one of the expected photos."""
    paths = {fact["image_path"] for fact in shown}
    covered = conn.execute(
        "select f.image_path from fact_frame ff join frame f on f.id = ff.frame_id where ff.fact_id = any(%s)",
        ([fact["id"] for fact in shown],),
    )

    return bool(set(photos) & (paths | {path for (path,) in covered}))


def failed_stage(row: dict) -> str | None:
    """Return where a wrong or partial answer went wrong: search never found the evidence, the agent found it but
    didn't use it, or it used it and still answered wrongly; None when right, unclear or there is no evidence."""
    if row["verdict"] in ("correct", UNCLEAR) or row["retrieved"] is None:
        return None

    if not row["retrieved"]:
        return "search"

    return "reading" if not row["cited"] else "answer"


def numbered_sources(sources: list[dict]) -> list[str]:
    """Return the cited facts as the lines the agent read, numbered [1] to [n] like the answer's markers."""
    return [f"[{number}]{fact_line(fact).split(']', 1)[1]}" for number, fact in enumerate(sources, start=1)]


def grade_input(row: dict) -> str:
    """Return what the judge is shown for one answer."""
    cited = "\n".join(row["sources"]) or "(none)"
    marked = "" if row["found"] else " (marked not found)"

    return (
        f"Question: {row['question']}\nReference: {row['expected'] or NOT_RECORDED}\n"
        f"Answer{marked}: {row['answer']}\nCited facts:\n{cited}"
    )


def grade(conn, row: dict, judge: Judge) -> Grade:
    """Ask the judge model to grade one answer."""
    response = llm.client().responses.parse(
        model=judge.model,
        instructions=JUDGE_INSTRUCTIONS,
        input=grade_input(row),
        text_format=Grade,
        reasoning={"effort": judge.effort},
    )
    llm.log_cost(conn, "judge", judge.model, response.usage)

    return response.output_parsed


def grade_batch(conn, rows: list[dict], judge: Judge) -> list[Grade]:
    """Grade several answers in one judge call, grading any it skipped one by one."""
    if len(rows) == 1:
        return [grade(conn, rows[0], judge)]

    response = llm.client().responses.parse(
        model=judge.model,
        instructions=BATCH_INSTRUCTIONS,
        input="\n\n".join(f"Answer {number}\n{grade_input(row)}" for number, row in enumerate(rows, start=1)),
        text_format=Grades,
        reasoning={"effort": judge.effort},
    )
    llm.log_cost(conn, "judge", judge.model, response.usage)

    graded = {item.number: item for item in (response.output_parsed.grades if response.output_parsed else [])}

    return [graded[number] if number in graded else grade(conn, row, judge) for number, row in enumerate(rows, start=1)]


def batches(rows: list[dict], size: int, seed: int = 0) -> list[list[int]]:
    """Deal the rows' positions into shuffled batches of at most size, never two answers to one question together."""
    groups: dict[str, list[int]] = {}

    for position, row in enumerate(rows):
        groups.setdefault(row["question"], []).append(position)

    order = list(groups.values())
    random.Random(seed).shuffle(order)
    count = max(math.ceil(len(rows) / max(1, size)), max(map(len, order), default=0))
    dealt: list[list[int]] = [[] for _ in range(count)]

    for dealt_so_far, position in enumerate(position for group in order for position in group):
        dealt[dealt_so_far % count].append(position)

    return [batch for batch in dealt if batch]


def grade_rows(rows: list[dict], judge: Judge, seed: int = 0) -> list[dict]:
    """Grade every row with the judge, in batches that run side by side, and return the graded rows."""
    dealt = batches(rows, judge.batch, seed)

    with ThreadPoolExecutor(JUDGE_PARALLEL) as pool:
        grades = list(
            pool.map(lambda batch: on_own_connection(grade_batch, [rows[position] for position in batch], judge), dealt)
        )

    graded = list(rows)

    for batch, batch_grades in zip(dealt, grades):
        for position, item in zip(batch, batch_grades):
            row = {**rows[position], "verdict": item.verdict, "supported": item.supported, "reason": item.reason}
            graded[position] = {**row, "stage": failed_stage(row)}

    return graded


def answered_row(conn, question: dict, mode: str, model: str, run: int) -> dict:
    """Answer one question in one mode and return its row, still without a grade."""
    result = MODES[mode](conn, question["question"], model, recordings=question["moments"])
    evidence = question.get("evidence")
    photos = question.get("photos")

    return {
        "question": question["question"],
        "kind": question["kind"],
        "expected": question["expected"],
        "mode": mode,
        "answer": result["answer"],
        "found": result["found"],
        "sources": numbered_sources(result["sources"]),
        "retrieved": mentions_evidence(evidence, result["shown"]) if evidence else None,
        "cited": mentions_evidence(evidence, result["sources"]) if evidence else None,
        "photo_found": found_photo(conn, photos, result["shown"]) if photos else None,
        "found_right": result["found"] == bool(question["expected"]),
        "model_calls": result["model_calls"],
        "seconds": result["seconds"],
        "usd": result["usd"],
        "run": run,
        "set": question["set"],
    }


def average(values: list) -> float:
    """Return the mean of the values, or 0 if there are none."""
    return sum(values) / len(values) if values else 0.0


def percent(value: float | None) -> str:
    """Return a share as a whole percentage, or a dash when nothing was measured."""
    return "-" if value is None else f"{value:.0%}"


def scored(rows: list[dict]) -> list[float]:
    """Return the points of the rows the judge could grade, leaving out unclear ones."""
    return [VERDICT_POINTS[row["verdict"]] for row in rows if row["verdict"] in VERDICT_POINTS]


def mode_scores(rows: list[dict]) -> dict:
    """Return the scores and averages for one mode's rows."""
    answerable = [row for row in rows if row["expected"]]
    unanswerable = [row for row in rows if not row["expected"]]

    return {
        "questions": len(rows),
        "score": average(scored(rows)),
        "answerable": average(scored(answerable)),
        "unanswerable": average(scored(unanswerable)),
        "unclear": sum(row["verdict"] == UNCLEAR for row in rows),
        "supported": average([row["supported"] for row in rows]),
        "retrieved": average([row["retrieved"] for row in rows if row["retrieved"] is not None]),
        "cited": average([row["cited"] for row in rows if row["cited"] is not None]),
        "photo_found": average(photos)
        if (photos := [row["photo_found"] for row in rows if row.get("photo_found") is not None])
        else None,
        "found_right": average([row["found_right"] for row in rows]),
        "model_calls": average([row["model_calls"] for row in rows]),
        "seconds": average([row["seconds"] for row in rows]),
        "usd": average([row["usd"] for row in rows]),
    }


def by_kind(rows: list[dict]) -> dict:
    """Return each kind of question's count and score."""
    kinds = dict.fromkeys(row["kind"] for row in rows)

    return {
        kind: {"questions": len(of_kind), "score": average(scored(of_kind))}
        for kind in kinds
        for of_kind in [[row for row in rows if row["kind"] == kind]]
    }


def spread(rows: list[dict]) -> tuple[float, float]:
    """Return the lowest and highest score among the repeats of a run."""
    scores = [
        average(scored([row for row in rows if row["run"] == run])) for run in dict.fromkeys(row["run"] for row in rows)
    ]

    return min(scores), max(scores)


def print_report(rows: list[dict], judge_usd: float) -> None:
    for row in rows:
        if row["verdict"] != "correct" or not row["supported"]:
            flag = row["verdict"] + ("" if row["supported"] else ", unsupported")
            print(f"  [{row['mode']}] {flag}: {row['question']}\n      {row['answer']}\n      judge: {row['reason']}")

    print(
        f"\n{'mode':<10} {'score':>6} {'answerable':>11} {'no answer':>10} {'unclear':>8} {'supported':>10} {'retrieved':>10}"
        f" {'cited':>6} {'photo':>6} {'found ok':>9} {'calls':>6} {'seconds':>8} {'$ each':>9}"
    )

    for mode in MODES:
        of_mode = [row for row in rows if row["mode"] == mode]
        totals = mode_scores(of_mode)

        if not of_mode:
            continue

        print(
            f"{mode:<10} {totals['score']:>6.0%} {totals['answerable']:>11.0%} {totals['unanswerable']:>10.0%}"
            f" {totals['unclear']:>8} {totals['supported']:>10.0%} {totals['retrieved']:>10.0%} {totals['cited']:>6.0%} {percent(totals['photo_found']):>6}"
            f" {totals['found_right']:>9.0%} {totals['model_calls']:>6.1f} {totals['seconds']:>8.1f}"
            f" {totals['usd']:>9.5f}"
        )

        low, high = spread(of_mode)

        if low != high:
            print(f"{'':<10} score ranged from {low:.0%} to {high:.0%} across repeats")

        flaky = unstable(of_mode, mode)

        if flaky:
            print(f"{'':<10} {len(flaky)} questions changed verdict between repeats")

        for kind, entry in by_kind(of_mode).items():
            print(f"{'':<10} {kind:<16} {entry['score']:>5.0%}  ({entry['questions']})")

    answers_usd = sum(row["usd"] for row in rows)
    print(
        f"\nThis run cost ${answers_usd + judge_usd:.4f}: ${answers_usd:.4f} for answers, ${judge_usd:.4f} for the judge."
    )


def question_points(rows: list[dict], mode: str) -> dict[str, list[float]]:
    """Return each question's points in one mode, one entry per repeat."""
    points: dict[str, list[float]] = {}

    for row in rows:
        if row["mode"] == mode and row["verdict"] in VERDICT_POINTS:
            points.setdefault(row["question"], []).append(VERDICT_POINTS[row["verdict"]])

    return points


def paired(before: dict[str, list[float]], after: dict[str, list[float]], draws: int = 10000) -> dict:
    """Compare two runs question by question: the mean change, a 95% bootstrap range for it, and what moved."""
    shared = sorted(set(before) & set(after))
    changes = [average(after[question]) - average(before[question]) for question in shared]
    rng = random.Random(0)
    means = sorted(average([rng.choice(changes) for _ in changes]) for _ in range(draws)) if changes else [0.0]

    return {
        "questions": len(shared),
        "change": average(changes),
        "low": means[int(0.025 * len(means))],
        "high": means[int(0.975 * len(means)) - 1],
        "better": [question for question, change in zip(shared, changes) if change > 0],
        "worse": [question for question, change in zip(shared, changes) if change < 0],
    }


def unstable(rows: list[dict], mode: str) -> list[str]:
    """Return the questions whose verdict differed between repeats of the same run."""
    return [question for question, points in question_points(rows, mode).items() if len(set(points)) > 1]


def print_comparison(before_rows: list[dict], after_rows: list[dict]) -> None:
    for mode in dict.fromkeys(row["mode"] for row in after_rows):
        result = paired(question_points(before_rows, mode), question_points(after_rows, mode))
        verdict = "better" if result["low"] > 0 else "worse" if result["high"] < 0 else "no clear change"

        print(
            f"\n{mode}: {result['change']:+.1%} per question over {result['questions']} questions"
            f" (95% range {result['low']:+.1%} to {result['high']:+.1%}): {verdict}."
            f" {len(result['better'])} better, {len(result['worse'])} worse."
        )

        for question in result["worse"]:
            print(f"  worse: {question}")

        flaky = unstable(after_rows, mode)

        if flaky:
            print(f"  {len(flaky)} questions changed verdict between repeats of this run")

    stages = [row["stage"] for row in after_rows if row.get("stage")]

    if stages:
        print(
            "\nWhere wrong answers went wrong: "
            + ", ".join(f"{stage} {stages.count(stage)}" for stage in dict.fromkeys(stages))
        )


def run_path(name: str) -> pathlib.Path:
    """Return where a saved run is, by file name or path."""
    return pathlib.Path(name) if pathlib.Path(name).exists() else RUNS_DIR / pathlib.Path(name).name


def load_run(name: str) -> list[dict]:
    """Return the rows of a saved run, by file name or path."""
    return json.loads(run_path(name).read_text())["rows"]


def save_run(rows: list[dict], model: str, judge_usd: float) -> None:
    """Write the run's rows and scores to a dated file in data/evals/runs, and keep a copy in storage."""
    RUNS_DIR.mkdir(parents=True, exist_ok=True)
    path = RUNS_DIR / f"{datetime.now():%Y-%m-%dT%H-%M-%S}.json"

    ran = dict.fromkeys(row["mode"] for row in rows)
    scores = {mode: mode_scores([row for row in rows if row["mode"] == mode]) for mode in ran}
    kinds = {mode: by_kind([row for row in rows if row["mode"] == mode]) for mode in ran}
    path.write_text(
        json.dumps(
            {
                "model": model,
                "judge": JUDGE_MODEL,
                "judge_usd": judge_usd,
                "scores": scores,
                "kinds": kinds,
                "rows": rows,
            },
            indent=2,
        )
    )
    storage.save(path)

    print(f"Saved to {path}")


def on_own_connection(work, *args, tries: int = 3):
    """Run work(conn, *args) on a database connection of its own, trying again if the connection drops."""
    for attempt in range(tries):
        try:
            with db.connect() as conn:
                done = work(conn, *args)
                conn.commit()

            return done
        except psycopg.OperationalError:
            if attempt == tries - 1:
                raise


def answer_all(jobs: list[tuple], model: str, parallel: int) -> list[dict]:
    """Answer every (question, mode, run) at once and return the rows, still without grades."""
    rows = []

    with ThreadPoolExecutor(max(1, parallel)) as answers:
        futures = [
            answers.submit(on_own_connection, answered_row, question, mode, model, run) for question, mode, run in jobs
        ]

        for done, future in enumerate(as_completed(futures), start=1):
            rows.append(future.result())
            print(f"  {done}/{len(jobs)} {rows[-1]['question']}", file=sys.stderr)

    return rows


def judge_cost() -> float:
    """Return what the judge has cost so far, to tell what one grading pass cost."""
    with db.connect() as conn:
        return db.step_cost(conn, "judge")


def costed_grading(rows: list[dict], judge: Judge, seed: int = 0) -> tuple[list[dict], float, float]:
    """Grade the rows and return them with what the grading cost and how many seconds it took."""
    before, started = judge_cost(), time.monotonic()
    graded = grade_rows(rows, judge, seed)

    return graded, judge_cost() - before, time.monotonic() - started


def kappa(first: list[str], second: list[str]) -> float:
    """Return Cohen's kappa: how much two sets of verdicts agree beyond what chance alone would give."""
    total = len(first)
    observed = average([a == b for a, b in zip(first, second)])
    chance = sum(first.count(label) / total * second.count(label) / total for label in set(first) | set(second))

    return 1.0 if chance == 1 else (observed - chance) / (1 - chance)


def check_judge(name: str, batch: int) -> int:
    """Grade a saved run's answers twice as usual, once one by one, and once more strictly; report how they agree."""
    rows = [row for row in load_run(name) if "sources" in row]

    if not rows:
        print(f"{name} has no cited facts saved; run the evals again to make one that does.")
        return 1

    settings = {
        "usual": Judge(batch=batch),
        "usual again": Judge(batch=batch),
        "one by one": Judge(batch=1),
        f"strict ({STRICT_JUDGE.effort}, one by one)": STRICT_JUDGE,
    }
    verdicts, supported = {}, {}

    for seed, (label, judge) in enumerate(settings.items(), start=1):
        graded, usd, seconds = costed_grading(rows, judge, seed)
        verdicts[label] = [row["verdict"] for row in graded]
        supported[label] = [row["supported"] for row in graded]
        scores = average(scored(graded))
        unclear = verdicts[label].count(UNCLEAR)
        print(f"{label:<28} score {scores:.1%}, {unclear} unclear, ${usd:.4f}, {seconds:.0f} s")

    labels = list(settings)
    print(f"\n{len(rows)} answers")

    for first, second in [
        (labels[0], labels[1]),
        (labels[0], labels[2]),
        (labels[2], labels[3]),
        (labels[0], labels[3]),
    ]:
        same = average([a == b for a, b in zip(verdicts[first], verdicts[second])])
        same_supported = average([a == b for a, b in zip(supported[first], supported[second])])
        print(
            f"{first} vs {second}: verdicts agree {same:.1%}, kappa {kappa(verdicts[first], verdicts[second]):.2f};"
            f" supported agrees {same_supported:.1%}"
        )

    print(f"\nWhere {labels[0]} and {labels[3]} disagree:")

    for row, usual, strict in zip(rows, verdicts[labels[0]], verdicts[labels[3]]):
        if usual != strict:
            print(f"  {usual} vs {strict}: {row['question']}")

    return 0


def search_one(conn, question: dict) -> dict:
    """Run the agent's first search for one question and return whether it found the evidence and photos."""
    window, phrases, usd = read_question(conn, question["question"])
    found = search_within(
        conn, question["question"], SEARCH_RESULTS, window, question["moments"], phrases=with_vectors(conn, phrases)
    )
    evidence = question.get("evidence")
    photos = question.get("photos")

    return {
        "question": question["question"],
        "kind": question["kind"],
        "retrieved": mentions_evidence(evidence, found) if evidence else None,
        "photo_found": found_photo(conn, photos, found) if photos else None,
        "usd": usd,
    }


def share(rows: list[dict], key: str) -> float | None:
    """Return the share of rows where key is true, among rows where it was checked."""
    checked = [row[key] for row in rows if row[key] is not None]

    return average(checked) if checked else None


def print_recall(rows: list[dict], seconds: float) -> None:
    for row in rows:
        if row["retrieved"] is False or row["photo_found"] is False:
            print(f"  missed: {row['question']}")

    print(f"\n{'kind':<16} {'questions':>9} {'evidence':>9} {'photo':>6}")

    for kind in dict.fromkeys(row["kind"] for row in rows):
        of_kind = [row for row in rows if row["kind"] == kind]
        print(
            f"{kind:<16} {len(of_kind):>9} {percent(share(of_kind, 'retrieved')):>9}"
            f" {percent(share(of_kind, 'photo_found')):>6}"
        )

    print(f"{'all':<16} {len(rows):>9} {percent(share(rows, 'retrieved')):>9} {percent(share(rows, 'photo_found')):>6}")
    print(f"\nSearched {len(rows)} questions in {seconds:.1f} s for ${sum(row['usd'] for row in rows):.4f}.")


def search_all(questions: list[dict], parallel: int) -> int:
    """Run the first search for every question with evidence or photos and report how often it found them."""
    started = time.monotonic()
    checked = [question for question in questions if question.get("evidence") or question.get("photos")]

    with ThreadPoolExecutor(max(1, parallel)) as pool:
        rows = list(pool.map(lambda question: on_own_connection(search_one, question), checked))

    print_recall(rows, time.monotonic() - started)

    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Grade the agent, and the plain baseline, on the test questions.")
    parser.add_argument("--limit", type=int, help="ask only the first few questions")
    parser.add_argument(
        "--mode",
        choices=[*MODES, "both"],
        action="append",
        help="modes to run (default: agent); both is agent and plain; no-nearby is the agent without nearby",
    )
    parser.add_argument("--model", default=AGENT_MODEL, help="the model that answers")
    parser.add_argument("--repeat", type=int, default=1, help="ask every question this many times, to see the spread")
    parser.add_argument("--set", choices=SETS, default="dev", help="dev while working; test only before a decision")
    parser.add_argument("--kind", action="append", help="ask only questions of these kinds")
    parser.add_argument("--parallel", type=int, default=PARALLEL, help="how many questions to ask at once")
    parser.add_argument("--batch", type=int, default=GRADE_BATCH, help="how many answers one judge call grades")
    parser.add_argument("--search", action="store_true", help="only check whether the first search finds the evidence")
    parser.add_argument("--against", help="a saved run to compare this run with, question by question")
    parser.add_argument("--compare", nargs=2, metavar=("BEFORE", "AFTER"), help="only compare two saved runs")
    parser.add_argument("--regrade", metavar="RUN", help="grade a saved run's answers again and save it as a new run")
    parser.add_argument("--check-judge", metavar="RUN", help="grade a saved run several ways and report agreement")
    args = parser.parse_args()

    if args.compare:
        print_comparison(load_run(args.compare[0]), load_run(args.compare[1]))
        return 0

    if args.check_judge:
        return check_judge(args.check_judge, max(1, args.batch))

    if args.regrade:
        before = json.loads(run_path(args.regrade).read_text())
        rows, judge_usd, _ = costed_grading(before["rows"], Judge(batch=max(1, args.batch)))
        print_report(rows, judge_usd)
        save_run(rows, before["model"], judge_usd)
        print_comparison(before["rows"], rows)
        return 0

    questions = [
        question
        for question in load_questions()
        if (args.set == "all" or question["set"] == args.set) and (not args.kind or question["kind"] in args.kind)
    ][: args.limit]

    if args.search:
        return search_all(questions, args.parallel)

    llm.require_price(JUDGE_MODEL)
    chosen = args.mode or ["agent"]
    modes = list(dict.fromkeys(mode for name in chosen for mode in (BOTH_MODES if name == "both" else (name,))))
    jobs = [(question, mode, run) for run in range(args.repeat) for question in questions for mode in modes]

    started = time.monotonic()
    rows, judge_usd, _ = costed_grading(answer_all(jobs, args.model, args.parallel), Judge(batch=max(1, args.batch)))
    position = {question["question"]: number for number, question in enumerate(questions)}
    rows.sort(key=lambda row: (row["run"], position[row["question"]], modes.index(row["mode"])))

    print_report(rows, judge_usd)
    print(f"Took {time.monotonic() - started:.0f} s for {len(rows)} answers.")
    save_run(rows, args.model, judge_usd)

    if args.against:
        print_comparison(load_run(args.against), rows)

    return 0


if __name__ == "__main__":
    sys.exit(main())
