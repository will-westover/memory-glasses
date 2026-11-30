"""A recording's kept files: its manifest, video and extras, fetched from storage when needed."""

import json

from server.shared import storage
from server.shared.config import DATA_DIR

MOMENTS_DIR = (DATA_DIR / "moments").resolve()


def manifest_of(recording_id: str) -> dict:
    """Return a recording's manifest, or an empty one if it can't be read."""
    path = (MOMENTS_DIR / recording_id / "manifest.json").resolve()

    if not path.is_relative_to(MOMENTS_DIR) or storage.local_copy(path) is None:
        return {}

    return json.loads(path.read_text())


def video_path(recording_id: str, download: bool = True):
    """Return the path of a recording's original video, or None if it wasn't kept."""
    folder = (MOMENTS_DIR / recording_id).resolve()
    video_file = manifest_of(recording_id).get("video_file")

    if not folder.is_relative_to(MOMENTS_DIR) or not video_file:
        return None

    path = folder / video_file

    if not download:
        return path if storage.exists(path) else None

    return storage.local_copy(path)


def current_extras(recording_id: str) -> dict:
    """Return the extra files kept with a recording, by name."""
    folder = MOMENTS_DIR / recording_id

    return {
        name: folder / name
        for name in manifest_of(recording_id).get("extras", [])
        if storage.local_copy(folder / name) is not None
    }
