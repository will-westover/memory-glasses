"""Scenes and things, with the model: a recording's frames are grouped into scenes, each scene is described with what
was said in it and the things and people seen, and all of it is stored with each sighting.
"""

from datetime import timedelta

from server import db
from server.shared import llm
from server.shared.config import SUMMARY_MODEL, minutes_seconds
from server.ingest.facts import frame_fact, recording_place_name, scene_span, vectors_for
from server.ingest.scenes import (
    Said,
    best_crop,
    group_frames,
    group_passages,
    group_scenes,
    listed_objects,
    narrate_scene,
    relevant,
    remember,
    summarise_scene,
    things_by_name,
    vector,
)


def said_by_passage(passages: list[list[dict]], said: list[Said]) -> list[tuple[list[dict], str]]:
    """Return each passage the model summarised with its summary, matched by passage number."""
    by_number = {item.passage: item.text for item in reversed(said)}

    return [(passage, by_number[number]) for number, passage in enumerate(passages, start=1) if number in by_number]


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

    save_said(conn, recording_id, scene_id, passages, told.said if told else [])

    return scene_id


def save_said(conn, recording_id: str, scene_id: int, passages: list[list[dict]], said: list[Said]) -> None:
    """Store what was said in each passage of a scene."""
    for passage, text in said_by_passage(passages, said):
        start = passage[0]["at"]
        db.save_passage(
            conn,
            recording_id,
            scene_id,
            start,
            start + timedelta(seconds=passage[-1]["end"] - passage[0]["start"]),
            text,
        )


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
        (person_id, frame["id"], scenes[scene], frame["at"], None, None, None, "seen", None)
        for scene, (frames, _) in enumerate(groups)
        for frame in frames
        for person_id in sorted({p["id"] for p in frame.get("people", []) if p["name"]})
    ]
    db.save_sightings(conn, rows)


def scene_inputs(conn, recording_id: str) -> tuple:
    """Return what a recording's scenes are made from: its frames, each frame's embedded text, and its passages."""
    _, lat, lon = db.recording_start_and_location(conn, recording_id)
    place = recording_place_name(conn, recording_id, lat, lon)

    frames = db.captioned_frames(conn, recording_id)
    passages = group_passages(db.transcript_lines(conn, recording_id))

    texts = [frame_fact(frame, place)["text"] for frame in frames]
    vectors = vectors_for(conn, texts, db.fact_vectors(conn, recording_id))

    return frames, {text: vectors[text] for text in texts}, [vectors[text] for text in texts], passages


def build_scenes_and_things(conn, recording_id: str) -> tuple[list[list[dict]], dict[str, str]]:
    """Describe and store a recording's scenes and things; return its passages and each frame text's embedding."""
    frames, frame_vectors, ordered, passages = scene_inputs(conn, recording_id)
    groups = group_scenes(frames, [vector(text) for text in ordered], passages)

    known: list[dict] = []
    described = describe_scenes(conn, groups, known)
    thing_texts = [f"{item['name']}: {item['details'] or ''}" for item in known]
    thing_vectors = llm.embed(conn, thing_texts, "embed") if thing_texts else []

    with conn.transaction():
        db.lock_recording(conn, recording_id)
        save_world(conn, recording_id, groups, described, known, thing_vectors)

    return passages, frame_vectors


def narrate_again(conn, recording_id: str) -> tuple[list[list[dict]], int]:
    """Write again each scene with speech, keeping its things; return the passages and how many were rewritten."""
    frames, _, ordered, passages = scene_inputs(conn, recording_id)
    groups = group_scenes(frames, [vector(text) for text in ordered], passages)
    stored = {scene["start"]: scene["id"] for scene in db.recording_scenes(conn, recording_id)}
    rewritten = 0

    for scene_frames, heard in groups:
        at = scene_span(scene_frames, heard)[0]

        if not heard or at not in stored:
            continue

        told, usage = narrate_scene(scene_frames, heard)
        llm.log_cost(conn, "scene-narrative", SUMMARY_MODEL, usage)

        if told is None:
            continue

        db.renarrate_scene(conn, stored[at], told.title, told.happened)
        save_said(conn, recording_id, stored[at], heard, told.said)
        rewritten += 1

    return passages, rewritten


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
