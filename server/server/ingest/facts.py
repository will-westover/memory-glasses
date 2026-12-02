"""Facts, the search index: each recording's facts written again from what is stored about it, without asking a model.

uv run python -m server.ingest.facts <recording id>...   (or --all)
"""

import argparse
import sys
from bisect import bisect_right
from datetime import timedelta

from server import db
from server.shared import llm
from server.shared.config import spoken_length
from server.shared.gps import place_for
from server.ingest.scenes import group_passages, spoken

KINDS = (
    "frame",
    "person",
    "object",
    "text",
    "speech",
    "said",
    "scene",
    "recording",
    "activity",
    "conversation",
    "change",
)


def at_place(place: str | None, room: str | None = None) -> str:
    """Return where it was, e.g. ' Room: Kitchen. At Home.', or nothing."""
    return (f" Room: {room}." if room else "") + (f" At {place}." if place else "")


def seen_from(place: str | None, room: str | None) -> str:
    """Return where the wearer stood when a thing was seen, e.g. ' Seen from the Kitchen. At Home.', or nothing."""
    return (f" Seen from the {room}." if room else "") + at_place(place)


def first_sentence(text: str) -> str:
    """Return the text up to its first full stop."""
    head, stop, _ = text.partition(". ")

    return head + "." if stop else text


def fact(kind: str, text: str, at, offset: float, end: float, **more) -> dict:
    """Return a fact with everything a stored fact needs."""
    return {
        "kind": kind,
        "text": text,
        "at": at,
        "offset_seconds": offset,
        "end_offset_seconds": end,
        "frame_id": None,
        "frame_ids": [],
        "title": None,
        "thing_id": None,
        "event_id": None,
    } | more


def covering(kind: str, text: str, frames: list[dict], **more) -> dict:
    """Return a fact that covers these frames, shown with the first of them."""
    return fact(
        kind,
        text,
        frames[0]["at"],
        frames[0]["offset_seconds"],
        frames[-1]["offset_seconds"],
        frame_id=frames[0]["id"],
        frame_ids=[frame["id"] for frame in frames],
        **more,
    )


def frame_fact(frame: dict, place: str | None, **more) -> dict:
    """Return the fact that describes one photo as a whole, with who was in it."""
    names = sorted({person["name"] for person in frame.get("people", []) if person["name"]})
    with_people = f" With {', '.join(names)}." if names else ""

    return covering("frame", f"{frame['summary']}{with_people}{at_place(place, frame.get('room'))}", [frame], **more)


def passage_fact(kind: str, text: str, passage: list[dict], **more) -> dict:
    """Return a fact that covers one passage of speech."""
    return fact(kind, text, passage[0]["at"], passage[0]["start"], passage[-1]["end"], **more)


def grouped_by(items: list, keys) -> dict:
    """Return, for each key `keys(item)` gives, the items it appears in, in order."""
    found: dict = {}

    for item in items:
        for key in keys(item):
            found.setdefault(key, []).append(item)

    return found


def scene_span(frames: list[dict], passages: list[list[dict]]) -> tuple:
    """Return when a scene starts, as (time, offset), and the offset it ends at."""
    starts = [(frame["offset_seconds"], frame["at"]) for frame in frames]
    starts += [(passage[0]["start"], passage[0]["at"]) for passage in passages]
    offset, at = min(starts)
    end = max([frame["offset_seconds"] for frame in frames] + [passage[-1]["end"] for passage in passages])

    return at, offset, end


def by_scene(scenes: list[dict], items: list, when) -> list[list]:
    """Split items among scenes: each goes to the last scene that started by its time, or the first."""
    starts = [scene["start"] for scene in scenes]
    found: list[list] = [[] for _ in scenes]

    for item in items:
        found[max(bisect_right(starts, when(item)) - 1, 0)].append(item)

    return found


def object_facts(sightings: list[dict], frames: dict, where: str, context: str) -> list[dict]:
    """Return one fact for each thing seen in a scene, and for each other name and look the scene gave it: what it was
    called, where it was and how it looked."""
    facts = []
    entries = grouped_by(sightings, lambda sighting: [(sighting["thing_id"], sighting["name"], sighting["details"])])

    for (thing_id, _, _), seen in entries.items():
        shown = sorted(
            {sighting["frame_id"]: frames[sighting["frame_id"]] for sighting in seen}.values(),
            key=lambda frame: frame["offset_seconds"],
        )
        places = "; ".join(dict.fromkeys(sighting["where"] for sighting in seen if sighting["where"]))
        details = f" {seen[0]['details'].rstrip('.')}." if seen[0]["details"] else ""
        screen = " Seen on a screen." if any(sighting["source"] == "screen" for sighting in seen) else ""
        text = f"{seen[0]['name']}: {places}.{details}{screen}{where} {context}"

        facts.append(covering("object", text, shown, thing_id=thing_id))

    return facts


def scene_facts(stored: dict, scene: dict, frames: list[dict], passages: list[list[dict]]) -> list[dict]:
    """Return one scene's summary, and a fact for each thing, person and piece of text seen in it."""
    room = frames[0].get("room") if frames else None
    where = at_place(stored["place"], room)
    context = first_sentence(scene["summary"] if scene["summary"] else frames[0]["summary"] if frames else "")
    in_scene = {"event_id": scene["id"]}
    facts = []

    if scene["summary"] and (frames or passages):
        text = f"{scene['summary']}{where}"
        frame_ids = [frame["id"] for frame in frames]
        facts.append(
            fact("scene", text, *scene_span(frames, passages), frame_ids=frame_ids, title=scene["title"], **in_scene)
        )

    by_id = {frame["id"]: frame for frame in stored["frames"]}
    things = [
        sighting
        for sighting in stored["sightings"]
        if sighting["event_id"] == scene["id"] and sighting["kind"] == "object" and sighting["frame_id"] in by_id
    ]
    seen = seen_from(stored["place"], room)
    facts += [{**item, **in_scene} for item in object_facts(things, by_id, seen, context)]

    people = grouped_by(
        frames, lambda frame: sorted({(p["id"], p["name"]) for p in frame.get("people", []) if p["name"]})
    )
    facts += [
        covering(
            "person",
            f"{name} was there.{where} {context}",
            shown,
            thing_id=person_id,
            **in_scene,
        )
        for (person_id, name), shown in people.items()
    ]

    texts = grouped_by(frames, lambda frame: list(dict.fromkeys(frame["texts"])))
    facts += [
        covering("text", f'Text on {surface}: "{text}".{where} {context}', shown, **in_scene)
        for (text, surface), shown in texts.items()
    ]

    return facts


def recording_fact(stored: dict) -> dict:
    """Return the fact for the whole recording: its title, overview, when it ran and for how long."""
    start, seconds = stored["start"].astimezone(), stored["seconds"]
    end = start + timedelta(seconds=seconds)
    text = (
        f'Recording "{stored["title"] or "untitled"}": {stored["overview"] or "no overview"} It ran from'
        f" {start:%a %d %b %H:%M:%S} to {end:%H:%M:%S}, {spoken_length(seconds)} long.{at_place(stored['place'])}"
    )
    root = next((event["id"] for event in stored["events"] if event["level"] == "recording"), None)

    return fact("recording", text, stored["start"], 0, seconds, title=stored["title"], event_id=root)


def event_span(stored: dict, event: dict) -> tuple:
    """Return when an event starts, as (time, offset into its recording), and the offset it ends at."""
    return (
        event["start"],
        (event["start"] - stored["start"]).total_seconds(),
        (event["end"] - stored["start"]).total_seconds(),
    )


def summary_facts(stored: dict) -> list[dict]:
    """Return a fact for each activity, covering its scenes' photos, for each conversation and for each passage's
    summary."""
    scene_parent = {event["id"]: event["parent_id"] for event in stored["events"] if event["level"] == "scene"}
    facts = []

    for event in stored["events"]:
        span, title, about = event_span(stored, event), event["title"], {"event_id": event["id"]}

        if event["level"] == "activity":
            frames = {
                sighting["frame_id"]
                for sighting in stored["sightings"]
                if scene_parent.get(sighting["event_id"]) == event["id"]
            }
            text = f"{title}: {event['summary']}"
            facts.append(fact("activity", text, *span, frame_ids=sorted(frames), title=title, **about))
        elif event["level"] == "conversation":
            text = f"Conversation: {title}. {event['summary']}" if title else f"Conversation: {event['summary']}"
            facts.append(fact("conversation", text, *span, title=title, **about))
        elif event["level"] == "passage" and event["summary"]:
            text = f"{event['summary']}{at_place(stored['place'])}"
            facts.append(fact("said", text, *span, event_id=event["parent_id"]))

    return facts


def change_facts(stored: dict) -> list[dict]:
    """Return a fact for each thing that had moved or changed since it was last seen."""
    changed = {
        (sighting["thing_id"], sighting["frame_id"]): sighting for sighting in stored["sightings"] if sighting["change"]
    }

    return [
        fact(
            "change",
            sighting["change"],
            sighting["at"],
            sighting["offset_seconds"],
            sighting["offset_seconds"],
            frame_ids=[sighting["frame_id"]],
            thing_id=sighting["thing_id"],
        )
        for sighting in changed.values()
    ]


def recording_facts(stored: dict) -> list[dict]:
    """Return every fact of one recording, made only from what is stored about it."""
    place, frames, passages = stored["place"], stored["frames"], stored["passages"]
    scenes = [event for event in stored["events"] if event["level"] == "scene"]
    seen = by_scene(scenes, frames, lambda frame: frame["at"]) if scenes else [frames]
    heard = by_scene(scenes, passages, lambda passage: passage[0]["at"]) if scenes else [passages]
    scene_ids = [scene["id"] for scene in scenes] or [None]
    facts = []

    for scene_id, members, spoken_here in zip(scene_ids, seen, heard):
        facts += [frame_fact(frame, place, event_id=scene_id) for frame in members]
        facts += [
            passage_fact("speech", f"{spoken(passage)}{at_place(place)}", passage, event_id=scene_id)
            for passage in spoken_here
        ]

    for scene, members, spoken_here in zip(scenes, seen, heard):
        facts += scene_facts(stored, scene, members, spoken_here)

    return facts + change_facts(stored) + summary_facts(stored) + [recording_fact(stored)]


def recording_place_name(conn, recording_id: str, lat: float | None, lon: float | None) -> str | None:
    """Return the name of the place a recording is filed at, else of the GPS place it started in."""
    filed = db.recording_place(conn, recording_id) or {}

    return filed.get("name") or place_for(lat, lon, db.gps_places(conn))


def stored_recording(conn, recording_id: str) -> dict:
    """Return everything stored about a recording that its facts are made from."""
    started_at, lat, lon = db.recording_start_and_location(conn, recording_id)
    title, overview = db.recording_overview(conn, recording_id)

    return {
        "place": recording_place_name(conn, recording_id, lat, lon),
        "start": started_at,
        "seconds": db.recording_length(conn, recording_id),
        "title": title,
        "overview": overview,
        "frames": db.captioned_frames(conn, recording_id),
        "passages": group_passages(db.transcript_lines(conn, recording_id)),
        "events": db.recording_events(conn, recording_id),
        "sightings": db.recording_sightings(conn, recording_id),
    }


def vectors_for(conn, texts: list[str], known: dict[str, str]) -> dict[str, str]:
    """Return an embedding for each text, embedding only the ones not already known."""
    missing = list(dict.fromkeys(text for text in texts if text not in known))

    return known | dict(zip(missing, llm.embed(conn, missing, "embed") if missing else []))


def project_day(conn, day: dict | None) -> None:
    """Write the fact about a day again from the day's summary."""
    if day is None or not day["summary"]:
        return

    text = f"{day['day']:%A %d %B}: {day['title']}. {day['summary']}"
    span = {"at": day["start"], "offset_seconds": 0, "end_offset_seconds": (day["end"] - day["start"]).total_seconds()}
    vectors = vectors_for(conn, [text], db.fact_vectors(conn, event_id=day["id"]))

    db.replace_day_fact(conn, day, {**span, "text": text, "title": day["title"]}, vectors[text])


def project_facts(conn, recording_id: str, known: dict[str, str] | None = None) -> dict[str, int]:
    """Delete and write again every fact of a recording and its day from what is stored, embedding only new text.
    Return how many there are of each kind."""
    facts = recording_facts(stored_recording(conn, recording_id))
    vectors = vectors_for(conn, [item["text"] for item in facts], db.fact_vectors(conn, recording_id) | (known or {}))

    with conn.transaction():
        db.replace_facts(conn, recording_id, facts, [vectors[item["text"]] for item in facts])
        project_day(conn, db.recording_day(conn, recording_id))

    conn.commit()

    return count_kinds(facts)


def project_recordings(conn, recording_ids: list[str]) -> None:
    """Write the facts of several recordings again."""
    for recording_id in recording_ids:
        project_facts(conn, recording_id)


def count_kinds(facts: list[dict]) -> dict[str, int]:
    """Return how many facts there are of each kind."""
    counts: dict[str, int] = {}

    for item in facts:
        counts[item["kind"]] = counts.get(item["kind"], 0) + 1

    return counts


def main() -> int:
    parser = argparse.ArgumentParser(description="Write recordings' facts again from what is stored, without a model.")
    parser.add_argument("recording_ids", nargs="*")
    parser.add_argument("--all", action="store_true", help="every recording")
    args = parser.parse_args()

    with db.connect() as conn:
        recording_ids = db.recording_ids_oldest_first(conn) if args.all else args.recording_ids

        for recording_id in recording_ids:
            counts = project_facts(conn, recording_id)
            print(recording_id, "  ".join(f"{counts.get(kind, 0)} {kind}" for kind in KINDS))

    return 0


if __name__ == "__main__":
    sys.exit(main())
