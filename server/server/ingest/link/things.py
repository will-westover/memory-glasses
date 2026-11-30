"""The linking step: each thing first seen in a recording is linked to the same thing seen before, by position where
it has a spot on the room map and by its photos otherwise. A link never moves anything, so it can be undone."""

from server import db
from server.ingest.link.nearby import nearby_matches
from server.ingest.link.photos import LINK_MODEL, photo_matches
from server.ingest.link.recognisable import recognisable_things
from server.shared import llm
from server.shared.config import SUMMARY_MODEL


def link_things(conn, recording_id: str) -> dict[str, int]:
    """Link each thing first seen in a recording to the same thing seen at the same place in other recordings."""
    place = db.recording_place(conn, recording_id)
    things = db.recording_things(conn, recording_id)

    if not things:
        return {"things": 0, "compared": 0, "linked": 0}

    llm.require_price(LINK_MODEL)
    llm.require_price(SUMMARY_MODEL)

    recognisable = recognisable_things(conn, things)
    nearby = nearby_matches(conn, recognisable)
    unmatched = [thing for thing in recognisable if thing["id"] not in nearby]
    by_photo, compared = photo_matches(conn, unmatched, recording_id, place["id"] if place else None)

    claims: dict[int, list[tuple]] = {}

    for thing_id, (earlier, reason) in (nearby | by_photo).items():
        claims.setdefault(earlier, []).append((thing_id, reason))

    linked = 0

    for earlier, claimed in claims.items():
        if len(claimed) == 1:
            db.link_things(conn, claimed[0][0], earlier, claimed[0][1])
            linked += 1

    return {"things": len(things), "nearby": len(nearby), "compared": compared, "linked": linked}
