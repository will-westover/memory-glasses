"""Link things seen in a recording to the same things seen at the same place before, by comparing their photos. Only things
that could be recognised again are compared."""

import base64
from concurrent.futures import ThreadPoolExecutor

import cv2
from pydantic import BaseModel, Field

from server import db
from server.shared import llm, storage
from server.shared.config import CAPTION_MODEL, DATA_DIR, SUMMARY_MODEL, PARALLEL_CALLS, NEIGHBOUR_METRES

CANDIDATES = 3
CROP_PIXELS = 384
CROP_MARGIN = 0.15
LINK_MODEL = CAPTION_MODEL

INSTRUCTIONS = """\
You compare photos of things seen by someone's camera glasses on different days. The first image is a thing just
seen; each later image is a candidate seen before. Decide whether the first is the very same object as one of the
candidates, not merely the same kind. Name the kind in each image first. Ignore differences from light, angle,
distance, blur or what is hidden. If more than one candidate could be it, or the crops are too poor to tell, say
none. A wrong match is worse than a missed one."""


DISTINCT_INSTRUCTIONS = """\
Below are things someone's camera glasses saw, each with a number, a name and details. Say which could be recognised
again as the same particular object in a later photo. Leave out anything that is not a lasting object, or is too
vague to find again (bare surfaces, materials, parts, light, shadows, shapes named only by colour or outline)."""


class Distinct(BaseModel):
    numbers: list[int] = Field(description="Numbers of the things that could be recognised again as the same one")


def distinct_things(conn, things: list[dict]) -> list[dict]:
    """Ask a text model which things could be recognised again as the very same object, and return those."""
    if not things:
        return []

    listed = "\n".join(f"{number}. {label(thing)}" for number, thing in enumerate(things, start=1))
    response = llm.client().responses.parse(
        model=SUMMARY_MODEL,
        instructions=DISTINCT_INSTRUCTIONS,
        input=listed,
        text_format=Distinct,
        reasoning={"effort": "low"},
    )
    llm.log_cost(conn, "link-distinct", SUMMARY_MODEL, response.usage)
    chosen = set(response.output_parsed.numbers) if response.output_parsed else set()

    return [thing for number, thing in enumerate(things, start=1) if number in chosen]


SPOT_INSTRUCTIONS = """\
Each new thing below was seen within a short distance of the earlier things listed under it, in the same room map.
Say which earlier thing, if any, is the same kind of object with nothing in the details that conflicts. If none is,
or more than one could be, say none."""


class SpotPick(BaseModel):
    number: int = Field(description="The number of the new thing")
    letter: str | None = Field(description="The letter of the earlier thing that is the same kind of object, or null")


class SpotPicks(BaseModel):
    picks: list[SpotPick]


def spot_matches(conn, things: list[dict]) -> dict[int, tuple[int, str]]:
    """Find, for things with a spot, an earlier thing of the same kind close by in the same room map, with one text
    call. Return {thing: (earlier thing, reason)}."""
    near = [
        (thing, close) for thing in things if (close := db.close_things(conn, thing["id"], NEIGHBOUR_METRES, True))
    ]

    if not near:
        return {}

    letters = "abcdefghijklmnopqrstuvwxyz"
    listed = "\n\n".join(
        f"{number}. {label(thing)}\n"
        + "\n".join(
            f"  {letter}) {label(other)}, {other['metres']:.1f} m away" for letter, other in zip(letters, close)
        )
        for number, (thing, close) in enumerate(near, start=1)
    )
    response = llm.client().responses.parse(
        model=SUMMARY_MODEL,
        instructions=SPOT_INSTRUCTIONS,
        input=listed,
        text_format=SpotPicks,
        reasoning={"effort": "low"},
    )
    llm.log_cost(conn, "link-spot", SUMMARY_MODEL, response.usage)
    found = {}

    for pick in response.output_parsed.picks if response.output_parsed else []:
        if not pick.letter or not 0 < pick.number <= len(near):
            continue

        thing, close = near[pick.number - 1]
        index = letters.find(pick.letter.strip().lower()[:1])

        if 0 <= index < len(close):
            reason = f"Same kind of thing, {close[index]['metres']:.1f} m from where it was"
            found[thing["id"]] = (close[index]["id"], reason)

    return found


class Match(BaseModel):
    seen_kind: str = Field(description="What kind of object the first image shows, in a few words")
    candidate_kind: str | None = Field(description="What kind of object the chosen candidate shows, or null")
    same_kind: bool = Field(
        description="True only if both are the same kind of object, and neither is part of the other"
    )
    same_as: int | None = Field(description="The number of the candidate that is the very same object, or null")
    certain: bool = Field(description="True only if the photos leave no real doubt")
    reason: str = Field(description="One short sentence on what decided it")


def crop_jpeg(image_path: str, box: list[float]) -> bytes | None:
    """Return a small JPEG of the boxed part of a photo, with some margin; None if it can't be read."""
    path = storage.local_copy(DATA_DIR / image_path)
    image = cv2.imread(str(path)) if path else None

    if image is None:
        return None

    height, width = image.shape[:2]
    left, top, box_width, box_height = box
    x0, y0 = max(0.0, left - CROP_MARGIN * box_width), max(0.0, top - CROP_MARGIN * box_height)
    x1, y1 = min(1.0, left + box_width * (1 + CROP_MARGIN)), min(1.0, top + box_height * (1 + CROP_MARGIN))
    piece = image[int(y0 * height) : int(y1 * height), int(x0 * width) : int(x1 * width)]

    if piece.size == 0:
        return None

    scale = CROP_PIXELS / max(piece.shape[:2])
    piece = cv2.resize(piece, None, fx=scale, fy=scale) if scale < 1 else piece
    ok, jpeg = cv2.imencode(".jpg", piece, [cv2.IMWRITE_JPEG_QUALITY, 85])

    return jpeg.tobytes() if ok else None


def crop(image_path: str, box: list[float]) -> str | None:
    """Return the boxed part of a photo as a data link for the model; None if it can't be read."""
    jpeg = crop_jpeg(image_path, box)

    return f"data:image/jpeg;base64,{base64.b64encode(jpeg).decode()}" if jpeg else None


def label(thing: dict) -> str:
    return f"{thing['name']} ({thing['details'] or 'no details'})"


def compare(thing: dict, candidates: list[dict]):
    """Ask a vision model which candidate, if any, is the same object. Return (Match, usage, shown)."""
    first = crop(thing["image_path"], thing["box"])
    shown = [
        (candidate, image)
        for candidate in candidates
        if (image := crop(candidate["image_path"], candidate["box"]))
    ]

    if not first or not shown:
        return None, None, []

    content = [
        {"type": "input_text", "text": f"Just seen: {label(thing)}"},
        {"type": "input_image", "image_url": first, "detail": "low"},
    ]

    for number, (candidate, image) in enumerate(shown, start=1):
        content += [
            {"type": "input_text", "text": f"Candidate {number}: {label(candidate)}"},
            {"type": "input_image", "image_url": image, "detail": "low"},
        ]

    response = llm.client().responses.parse(
        model=LINK_MODEL,
        instructions=INSTRUCTIONS,
        input=[{"role": "user", "content": content}],
        text_format=Match,
        reasoning={"effort": "medium"},
    )

    return response.output_parsed, response.usage, [candidate for candidate, _ in shown]


def link_recording(conn, recording_id: str) -> dict[str, int]:
    """Link each thing first seen in a recording to the same thing seen at the same place in other recordings."""
    place = db.recording_place(conn, recording_id)
    things = db.recording_things(conn, recording_id)

    if not things:
        return {"things": 0, "compared": 0, "linked": 0}

    llm.require_price(LINK_MODEL)
    llm.require_price(SUMMARY_MODEL)
    particular = distinct_things(conn, things)
    by_spot = spot_matches(conn, particular)
    pairs = [
        (thing, candidates)
        for thing in particular
        if thing["id"] not in by_spot
        and (
            candidates := db.link_candidates(
                conn, thing["id"], recording_id, place["id"] if place else None, CANDIDATES
            )
        )
    ]

    with ThreadPoolExecutor(PARALLEL_CALLS) as pool:
        results = list(pool.map(lambda pair: compare(*pair), pairs))

    chosen: dict[int, list[tuple]] = {}

    for thing_id, (earlier, reason) in by_spot.items():
        chosen.setdefault(earlier, []).append((thing_id, reason))

    for (thing, _), (match, usage, shown) in zip(pairs, results):
        if usage is not None:
            llm.log_cost(conn, "link", LINK_MODEL, usage)

        if match and match.certain and match.same_kind and match.same_as and 0 < match.same_as <= len(shown):
            chosen.setdefault(shown[match.same_as - 1]["id"], []).append((thing["id"], match.reason))

    linked = 0

    for earlier, claims in chosen.items():
        if len(claims) == 1:
            db.link_things(conn, claims[0][0], earlier, claims[0][1])
            linked += 1

    conn.commit()

    return {"things": len(things), "by_spot": len(by_spot), "compared": len(pairs), "linked": linked}
