from datetime import datetime, timedelta, timezone

import numpy as np
import pytest

from server.ingest.facts import frame_fact, recording_facts
from server.ingest.scenes import Said, Scene, Thing, group_frames, group_passages, group_scenes
from server.ingest.world import remember_scene, said_by_passage

ZONE = timezone(timedelta(hours=-7))
EVENING = datetime(2026, 11, 10, 19, 54, tzinfo=ZONE)


def line(start, end, text, speaker="A"):
    return {"at": EVENING, "start": start, "end": end, "speaker": speaker, "text": text}


def frame(frame_id, offset, objects=(), texts=(), room=None, people=()):
    return {
        "id": frame_id,
        "at": EVENING,
        "offset_seconds": offset,
        "summary": "Making coffee. Steam rises.",
        "objects": [{"name": name, "location": location} for name, location in objects],
        "texts": list(texts),
        "room": room,
        "people": [{"id": index, "name": name} for index, name in enumerate(people, start=1)],
    }


ALIKE = np.array([1.0, 0.0])
DIFFERENT = np.array([0.0, 1.0])


def test_short_lines_are_joined_into_one_passage():
    lines = [line(0, 2, "And um"), line(2, 5, "this is where I sleep"), line(5, 7, "it's comfortable")]

    assert group_passages(lines) == [lines]


def test_a_long_pause_starts_a_new_passage():
    lines = [line(0, 2, "first thought"), line(30, 32, "much later")]

    assert group_passages(lines) == [[lines[0]], [lines[1]]]


def test_a_box_is_kept_inside_the_picture():
    from server.db.recordings import clean_box

    assert clean_box([0.9, -0.1, 0.5, 0.3]) == [0.9, 0.0, pytest.approx(0.1), 0.3]
    assert clean_box([0.1, 0.2]) is None


def test_a_renamed_thing_still_gets_the_box_of_the_object_it_was_said_to_be():
    from server.ingest.scenes import object_boxes

    photo = frame(5, 0.0)
    photo["objects"] = [{"name": "green bean pods", "location": "in a bowl", "box": [0, 0.5, 0.25, 0.25]}]

    assert object_boxes([photo], ["1.1", "1.9", "x"]) == {5: [0.0, 0.5, 0.25, 0.25]}


def test_a_frame_fact_names_the_people_and_room():
    fact = frame_fact(frame(1, 0.0, room="Kitchen", people=["Friend 1"]), "Home")

    assert fact["text"] == "Making coffee. Steam rises. With Friend 1. Room: Kitchen. At Home."
    assert fact["frame_ids"] == [1]


def test_a_passage_stops_before_it_gets_too_long():
    forty_words = " ".join(["word"] * 40)
    lines = [line(0, 10, forty_words), line(10, 20, forty_words), line(20, 21, "short")]

    assert group_passages(lines) == [[lines[0]], [lines[1], lines[2]]]


def test_frames_that_look_alike_in_one_room_are_one_scene():
    frames = [frame(1, 0.0, room="Kitchen"), frame(2, 6.0, room="Kitchen"), frame(3, 12.0, room="Kitchen")]

    assert group_frames(frames, [ALIKE] * 3) == [([0, 1, 2], "end")]


def test_a_scene_ends_when_the_room_changes():
    frames = [frame(1, 0.0, room="Kitchen"), frame(2, 6.0, room="Hallway")]

    assert group_frames(frames, [ALIKE, ALIKE]) == [([0], "room changed"), ([1], "end")]


def test_a_scene_ends_after_a_long_gap():
    frames = [frame(1, 0.0), frame(2, 100.0)]

    assert group_frames(frames, [ALIKE, ALIKE]) == [([0], "gap"), ([1], "end")]


def test_a_scene_ends_when_it_gets_too_long():
    frames = [frame(index, index * 20.0) for index in range(8)]

    groups = group_frames(frames, [ALIKE] * 8)

    assert [members for members, _ in groups] == [[0, 1, 2, 3, 4, 5], [6, 7]]
    assert groups[0][1] == "length"


def test_a_scene_ends_when_the_photo_looks_different():
    frames = [frame(1, 0.0), frame(2, 6.0), frame(3, 12.0)]

    assert group_frames(frames, [ALIKE, ALIKE, DIFFERENT]) == [([0, 1], "looks different"), ([2], "end")]


def test_one_odd_photo_does_not_split_a_scene():
    frames = [frame(1, 0.0), frame(2, 6.0), frame(3, 12.0), frame(4, 18.0)]

    assert group_frames(frames, [ALIKE, ALIKE, DIFFERENT, ALIKE]) == [([0, 1, 2, 3], "end")]


def test_speech_joins_the_scene_it_starts_in():
    frames = [frame(1, 0.0, room="Kitchen"), frame(2, 40.0, room="Hallway")]
    early, late = [line(-3, 2, "before the first photo")], [line(45, 50, "in the hallway")]

    groups = group_scenes(frames, [ALIKE, ALIKE], [early, late])

    assert groups == [([frames[0]], [early]), ([frames[1]], [late])]


def test_speech_without_photos_is_split_by_length():
    passages = [[line(0, 5, "one")], [line(60, 65, "two")], [line(130, 135, "three")]]

    assert [len(heard) for _, heard in group_scenes([], [], passages)] == [2, 1]


def stored(frames, events, sightings=(), passages=()):
    return {
        "place": "Home",
        "start": EVENING,
        "seconds": 60.0,
        "title": "Evening",
        "overview": "Coffee.",
        "frames": frames,
        "passages": list(passages),
        "events": events,
        "sightings": list(sightings),
        "person_things": {1: 101},
    }


def event(event_id, level, offset, end, summary, title=None, parent=None):
    return {
        "id": event_id,
        "level": level,
        "parent_id": parent,
        "start": EVENING + timedelta(seconds=offset),
        "end": EVENING + timedelta(seconds=end),
        "title": title,
        "summary": summary,
    }


def sighting(thing_id, frame_id, scene, name, where, details="", change=None):
    return {
        "thing_id": thing_id,
        "kind": "object",
        "name": name,
        "frame_id": frame_id,
        "event_id": scene,
        "at": EVENING,
        "offset_seconds": 0.0,
        "where": where,
        "details": details,
        "source": "seen",
        "change": change,
    }


def timed(frame_id, offset, **more):
    return {**frame(frame_id, offset, **more), "at": EVENING + timedelta(seconds=offset)}


def by_kind(facts):
    found = {}

    for fact in facts:
        found.setdefault(fact["kind"], []).append(fact)

    return found


def test_a_scene_gives_each_thing_person_and_text_once():
    frames = [
        timed(1, 0.0, texts=[("EXIT", "sign")], people=["Friend 1"]),
        timed(2, 6.0, texts=[("EXIT", "sign")], people=["Friend 1", "Friend 2"]),
    ]
    events = [event(7, "scene", 0, 6, "They make coffee. It is early.", "Coffee")]
    sightings = [
        sighting(5, 1, 7, "edamame", "in a bowl", "bright green pods"),
        sighting(5, 2, 7, "edamame", "in a bowl", "bright green pods"),
        sighting(6, 2, 7, "white blanket", "on the chair", "fluffy"),
        sighting(6, 2, 7, "gray blanket", "on the chair", "soft"),
    ]

    facts = by_kind(recording_facts(stored(frames, events, sightings)))

    assert facts["scene"][0]["title"] == "Coffee"
    assert facts["scene"][0]["text"] == "They make coffee. It is early. At Home."
    assert facts["scene"][0]["end_offset_seconds"] == 6.0
    assert [fact["text"] for fact in facts["object"]] == [
        "edamame: in a bowl. bright green pods. At Home. They make coffee.",
        "white blanket: on the chair. fluffy. At Home. They make coffee.",
        "gray blanket: on the chair. soft. At Home. They make coffee.",
    ]
    assert facts["object"][0]["frame_ids"] == [1, 2]
    assert {fact["text"].split(".")[0]: fact["frame_ids"] for fact in facts["person"]} == {
        "Friend 1 was there": [1, 2],
        "Friend 2 was there": [2],
    }
    assert facts["person"][0]["thing_id"] == 101
    assert len(facts["text"]) == 1
    assert {fact["event_id"] for fact in facts["frame"]} == {7}


def test_photos_and_speech_go_to_the_scene_they_fall_in():
    frames = [timed(1, 0.0), timed(2, 40.0), timed(3, 50.0)]
    events = [event(7, "scene", -3, 30, "First."), event(8, "scene", 40, 55, "Second.")]
    early, late = [line(-3, 2, "before the first photo")], [line(45, 50, "later")]
    early[0]["at"], late[0]["at"] = EVENING - timedelta(seconds=3), EVENING + timedelta(seconds=45)

    facts = by_kind(recording_facts(stored(frames, events, passages=[early, late])))

    assert [(fact["frame_id"], fact["event_id"]) for fact in facts["frame"]] == [(1, 7), (2, 8), (3, 8)]
    assert [fact["event_id"] for fact in facts["speech"]] == [7, 8]
    assert facts["scene"][1]["frame_ids"] == [2, 3]


def test_summaries_said_and_changes_come_from_their_rows():
    frames = [timed(1, 0.0)]
    events = [
        event(7, "scene", 0, 10, "Working.", parent=9),
        event(9, "activity", 0, 10, "Wrote code.", "Coding"),
        event(10, "conversation", 2, 8, "About lunch.", "Lunch"),
        event(11, "passage", 2, 8, "A asked about lunch.", parent=7),
    ]
    sightings = [sighting(5, 1, 7, "mug", "on desk", change="The mug moved to the desk.")]

    facts = by_kind(recording_facts(stored(frames, events, sightings)))

    assert facts["activity"][0]["text"] == "Coding: Wrote code."
    assert facts["activity"][0]["frame_ids"] == [1]
    assert facts["conversation"][0]["text"] == "Conversation: Lunch. About lunch."
    assert (facts["said"][0]["text"], facts["said"][0]["event_id"]) == ("A asked about lunch. At Home.", 7)
    assert (facts["change"][0]["text"], facts["change"][0]["thing_id"]) == ("The mug moved to the desk.", 5)
    assert facts["recording"][0]["text"].startswith('Recording "Evening": Coffee. It ran from')


def test_without_a_model_answer_objects_are_merged_by_name():
    frames = [frame(1, 0.0, objects=[("Mug", "on desk")]), frame(2, 6.0, objects=[("mug", "in hand")])]
    known = []

    remember_scene(frames, None, known, 0)

    assert [(item["name"], [sighting[0]["id"] for sighting in item["sightings"]]) for item in known] == [("Mug", [1, 2])]


def test_a_thing_seen_again_in_a_later_scene_stays_one_thing():
    first, later = frame(1, 0.0), frame(2, 90.0)
    known = []

    def scene(same_as):
        thing = Thing(
            name="mug", where="on desk", details="blue", photos=[1], same_as=same_as, on_screen=False, objects=[]
        )
        return Scene(title="t", happened="Working.", things=[thing], said=[])

    remember_scene([first], scene(None), known, 0)
    remember_scene([later], scene("K1"), known, 1)

    assert len(known) == 1
    assert [sighting[0]["id"] for sighting in known[0]["sightings"]] == [1, 2]


def test_speech_summaries_go_to_the_passage_they_name():
    first, second, third = [line(0, 2, "one")], [line(10, 12, "two")], [line(20, 22, "three")]
    said = [Said(passage=3, text="About three."), Said(passage=1, text="About one."), Said(passage=9, text="Stray.")]

    assert said_by_passage([first, second, third], said) == [(first, "About one."), (third, "About three.")]


def test_a_scene_is_shown_things_from_its_rooms_and_the_scene_before():
    from server.ingest.scenes import relevant

    kitchen, hall, bedroom = frame(1, 0.0, room="Kitchen"), frame(2, 40.0, room="Hall"), frame(3, 80.0, room="Bedroom")
    mug = {"label": "K1", "sightings": [(kitchen, "", "", "seen", 0, None)]}
    keys = {"label": "K2", "sightings": [(hall, "", "", "seen", 1, None)]}
    lamp = {"label": "K3", "sightings": [(bedroom, "", "", "seen", 0, None)]}

    assert relevant([mug, keys, lamp], [frame(4, 120.0, room="Kitchen")], 2) == [mug, keys]
