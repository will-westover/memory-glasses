from server.evals import batches, by_kind, kappa, mentions_evidence, mode_scores


def row(verdict, expected="Four.", supported=True, hit=True):
    return {
        "verdict": verdict,
        "expected": expected,
        "supported": supported,
        "retrieved": hit,
        "cited": hit,
        "found_right": True,
        "kind": "said",
        "model_calls": 2,
        "seconds": 3.0,
        "usd": 0.001,
    }


def test_retrieved_ignores_case_and_needs_one_phrase():
    shown = [{"text": "A: In this module we have Four Crew Quarters."}]

    assert mentions_evidence(["four crew quarters", "something else"], shown)
    assert not mentions_evidence(["telephone box"], shown)


def test_scores_split_answerable_from_unanswerable():
    rows = [
        row("correct"),
        row("partial"),
        row("wrong", expected=None, hit=None),
        row("correct", expected=None, hit=None),
    ]

    totals = mode_scores(rows)

    assert totals["score"] == 0.625
    assert totals["answerable"] == 0.75
    assert totals["unanswerable"] == 0.5
    assert totals["retrieved"] == 1.0


def test_scores_are_grouped_by_kind():
    rows = [row("correct"), row("wrong"), {**row("correct"), "kind": "seen"}]

    assert by_kind(rows) == {"said": {"questions": 2, "score": 0.5}, "seen": {"questions": 1, "score": 1.0}}


def test_unclear_verdicts_are_counted_but_not_scored():
    totals = mode_scores([row("correct"), row("unclear"), row("wrong")])

    assert totals["score"] == 0.5
    assert totals["unclear"] == 1


def test_batches_never_hold_two_answers_to_one_question():
    rows = [{"question": f"q{number % 7}"} for number in range(30)]

    dealt = batches(rows, 4)

    assert sorted(position for batch in dealt for position in batch) == list(range(30))
    assert all(len(batch) <= 5 for batch in dealt)
    assert all(len({rows[position]["question"] for position in batch}) == len(batch) for batch in dealt)


def test_kappa_is_one_for_full_agreement_and_zero_for_chance():
    assert kappa(["correct", "wrong"], ["correct", "wrong"]) == 1.0
    assert kappa(["correct", "correct", "wrong", "wrong"], ["correct", "wrong", "correct", "wrong"]) == 0.0
