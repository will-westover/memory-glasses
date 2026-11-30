"""Build a recording's world with the model: its scenes, what was said in them, the things and people seen, links to
things seen before, what changed, activities, conversations and its day; then write its facts from all of that.

uv run python -m server.ingest.world <recording id>...
uv run python -m server.ingest.world <recording id> --scenes
"""

import argparse
import sys
from datetime import timedelta

from server import db
from server.shared import llm
from server.shared.config import SUMMARY_MODEL, minutes_seconds
from server.ingest.activities import write_activities
from server.ingest.changes import write_changes
from server.ingest.facts import KINDS, frame_fact, project_facts, scene_span, vectors_for
from server.ingest.link import link_recording
from server.ingest.overview import write_overview
from server.ingest.spots import place_things
from server.shared.gps import place_for
from server.ingest.scenes import (
    Said,
    best_crop,
    group_frames,
    group_passages,
    group_scenes,
    listed_objects,
    relevant,
    remember,
    summarise_scene,
    things_by_name,
    vector,
)


def said_by_passage(passages: list[list[dict]], said: list[Said]) -> list[tuple[list[dict], str]]:
    """Return each passage the model summarised with its summary, matched by passage number."""
    by_number = {item.passage: item.text for item in reversed(said)}

    return [
        (passage, by_number[number]) for number, passage in enumerate(passages, start=1) if number in by_number
    ]


def remember_scene(frames: list[dict], described, known: list[dict], scene: int) -> None:
    """Add each thing a scene saw to `known`, with its sightings."""
    for thing in described.things if described else things_by_name(frames):
        shown = [frames[number - 1] for number in sorted(set(thing.photos)) if 0 < number <= len(frames)]

        if shown:
            remember(known, thing, shown, scene, listed_objects(frames, thing.objects))


def describe_scenes(conn, groups: list[tuple[list, list]], known: list[dict]) -> list:
    """Ask about each scene in order, so each knows what earlier scenes in its rooms saw, and return what each was."""
    described = []

    for scene, (frames, passages) in enumerate(groups):
        told, costs = summarise_scene(frames, passages, relevant(known, frames, scene))

        for step, usage in costs:
            if usage is not None:
                llm.log_cost(conn, step, SUMMARY_MODEL, usage)

        remember_scene(frames, told, known, scene)
        described.append(told)

    return described


def save_scene(conn, recording_id: str, frames: list[dict], passages: list[list[dict]], told) -> int:
    """Store one scene and what was said in each of its passages, and return the scene's id."""
    at, offset, end = scene_span(frames, passages)
    scene_id = db.save_scene(
        conn,
        recording_id,
        at,
        at + timedelta(seconds=end - offset),
        told.title if told else None,
        told.happened if told else None,
    )

    for passage, text in said_by_passage(passages, told.said if told else []):
        start = passage[0]["at"]
        db.save_passage(conn, recording_id, scene_id, start, start + timedelta(seconds=passage[-1]["end"] - passage[0]["start"]), text)

    return scene_id


def save_world(conn, recording_id: str, groups: list, described: list, known: list[dict], vectors: list[str]) -> None:
    """Store the recording's scenes, what was said in them, its things and people, and each sighting of them."""
    db.forget_world(conn, recording_id)

    scenes = [save_scene(conn, recording_id, frames, heard, told) for (frames, heard), told in zip(groups, described)]
    things = {item["label"]: db.new_thing(conn, item["name"], item["details"], *best_crop(item)) for item in known}
    db.save_thing_vectors(conn, {things[item["label"]]: vector for item, vector in zip(known, vectors)})

    rows = [
        (things[item["label"]], frame["id"], scenes[scene], frame["at"], where, details, box, source, name)
        for item in known
        for frame, where, details, source, name, scene, box in item["sightings"]
    ]
    rows += [
        (db.person_thing(conn, person_id, name), frame["id"], scenes[scene], frame["at"], None, None, None, "seen", None)
        for scene, (frames, _) in enumerate(groups)
        for frame in frames
        for person_id, name in sorted({(p["id"], p["name"]) for p in frame.get("people", []) if p["name"]})
    ]
    db.save_sightings(conn, rows)


def scene_inputs(conn, recording_id: str) -> tuple:
    """Return what a recording's scenes are made from: its frames, each frame's embedded text, and its passages."""
    _, lat, lon = db.recording_start_and_location(conn, recording_id)
    place = place_for(lat, lon, db.gps_places(conn))

    frames = db.captioned_frames(conn, recording_id)
    passages = group_passages(db.transcript_lines(conn, recording_id))

    texts = [frame_fact(frame, place)["text"] for frame in frames]
    vectors = vectors_for(conn, texts, db.fact_vectors(conn, recording_id))

    return frames, {text: vectors[text] for text in texts}, [vectors[text] for text in texts], passages


def build_world(conn, recording_id: str) -> dict[str, int]:
    """Build a recording's world with the model and write its facts. Return how many facts of each kind it has."""
    llm.require_price(SUMMARY_MODEL)

    frames, frame_vectors, ordered, passages = scene_inputs(conn, recording_id)
    groups = group_scenes(frames, [vector(text) for text in ordered], passages)

    known: list[dict] = []
    described = describe_scenes(conn, groups, known)
    thing_texts = [f"{item['name']}: {item['details'] or ''}" for item in known]
    thing_vectors = llm.embed(conn, thing_texts, "embed") if thing_texts else []

    with conn.transaction():
        db.lock_recording(conn, recording_id)
        save_world(conn, recording_id, groups, described, known, thing_vectors)

    place_things(conn, recording_id)
    conn.commit()
    link_recording(conn, recording_id)
    write_changes(conn, recording_id)

    for later in db.later_recordings_seeing_again(conn, recording_id):
        write_changes(conn, later)
        project_facts(conn, later)

    write_overview(conn, recording_id)
    write_activities(conn, recording_id, passages)

    return project_facts(conn, recording_id, frame_vectors)


def print_scenes(conn, recording_id: str) -> None:
    """Print the scenes a recording would get, how long each is and why each ended, without calling a model."""
    frames, _, ordered, passages = scene_inputs(conn, recording_id)
    groups = group_frames(frames, [vector(text) for text in ordered])

    print(f"{recording_id}: {len(frames)} frames, {len(passages)} passages, {len(groups)} scenes")

    for members, reason in groups:
        start, end = frames[members[0]]["offset_seconds"], frames[members[-1]]["offset_seconds"]
        rooms = {frames[index].get("room") for index in members} - {None}

        print(
            f"  {minutes_seconds(start):>6} to {minutes_seconds(end):>6}  {len(members):>3} frames  {reason:<16} {', '.join(rooms)}"
        )


def main() -> int:
    parser = argparse.ArgumentParser(description="Build recordings' worlds with the model, then their facts.")
    parser.add_argument("recording_ids", nargs="+")
    parser.add_argument("--scenes", action="store_true", help="only print the scenes each recording would get")
    args = parser.parse_args()

    with db.connect() as conn:
        for recording_id in args.recording_ids:
            if args.scenes:
                print_scenes(conn, recording_id)
                continue

            counts = build_world(conn, recording_id)
            print(recording_id, "  ".join(f"{counts.get(kind, 0)} {kind}" for kind in KINDS))

        usd = db.step_cost(conn, "embed") + db.step_cost(conn, "summary")

    print(f"Total spent on summaries and embedding so far: ${usd:.5f}.")

    return 0


if __name__ == "__main__":
    sys.exit(main())
