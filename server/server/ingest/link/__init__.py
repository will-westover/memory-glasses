"""Linking a thing seen in a recording to the same thing seen before: which things could be recognised again
(recognisable.py), a match by position on the room map (nearby.py), a check of the two photos (photos.py), and the
step that runs them in order (things.py)."""


def label(thing: dict) -> str:
    """Return a thing as the model reads it: its name and details."""
    return f"{thing['name']} ({thing['details'] or 'no details'})"
