"""Match things by their photos: a vision model compares a crop of each thing with crops of the closest-reading
earlier things at the same place, and says which, if any, is the very same object."""

import base64
from concurrent.futures import ThreadPoolExecutor

import cv2
from pydantic import BaseModel, Field

from server import db
from server.ingest.link import label
from server.shared import llm, storage
from server.shared.config import CAPTION_MODEL, DATA_DIR, PARALLEL_CALLS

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


def compare(thing: dict, candidates: list[dict]):
    """Ask a vision model which candidate, if any, is the same object. Return (Match, usage, shown)."""
    first = crop(thing["image_path"], thing["box"])
    shown = [
        (candidate, image) for candidate in candidates if (image := crop(candidate["image_path"], candidate["box"]))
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


def photo_matches(conn, things: list[dict], recording_id: str, place_id: int | None) -> tuple[dict, int]:
    """Compare each thing's photo with earlier ones; return ({thing: (earlier thing, reason)}, how many were compared)."""
    pairs = [
        (thing, candidates)
        for thing in things
        if (candidates := db.link_candidates(conn, thing["id"], recording_id, place_id, CANDIDATES))
    ]

    with ThreadPoolExecutor(PARALLEL_CALLS) as pool:
        results = list(pool.map(lambda pair: compare(*pair), pairs))

    found = {}

    for (thing, _), (match, usage, shown) in zip(pairs, results):
        if usage is not None:
            llm.log_cost(conn, "link", LINK_MODEL, usage)

        if match and match.certain and match.same_kind and match.same_as and 0 < match.same_as <= len(shown):
            found[thing["id"]] = (shown[match.same_as - 1]["id"], match.reason)

    return found, len(pairs)
