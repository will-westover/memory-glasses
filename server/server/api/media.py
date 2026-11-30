"""Sound clips and face crops cut from stored files for the routes."""

import io
import wave

import cv2

from server.shared import storage
from server.shared.config import DATA_DIR

WAV_HEADER_BYTES = 4096
FACE_CROP_MARGIN = 0.35


def wav_layout(header: bytes) -> tuple[int, int, int, int, int]:
    """Read a WAV header: return channels, frame rate, bytes per sample, where the sound starts and how many bytes it has."""
    position, channels, rate, width = 12, 1, 0, 2

    while position + 8 <= len(header):
        name, size = header[position : position + 4], int.from_bytes(header[position + 4 : position + 8], "little")

        if name == b"fmt ":
            channels = int.from_bytes(header[position + 10 : position + 12], "little")
            rate = int.from_bytes(header[position + 12 : position + 16], "little")
            width = int.from_bytes(header[position + 22 : position + 24], "little") // 8
        elif name == b"data":
            return channels, rate, width, position + 8, size

        position += 8 + size + size % 2

    raise ValueError("no sound in this WAV header")


def audio_clip(read, start: float, end: float) -> bytes:
    """Return the part of a WAV file between two times as a WAV file of its own, reading only the bytes it needs."""
    channels, rate, width, data_start, data_size = wav_layout(read(0, WAV_HEADER_BYTES - 1))
    block = channels * width
    frames = data_size // block
    first = min(max(0, int(start * rate)), frames)
    last = min(max(first, int(end * rate)), frames)
    sound = read(data_start + first * block, data_start + last * block - 1) if last > first else b""

    out = io.BytesIO()

    with wave.open(out, "wb") as clip:
        clip.setnchannels(channels)
        clip.setsampwidth(width)
        clip.setframerate(rate)
        clip.writeframes(sound)

    return out.getvalue()


def face_jpeg(face_row) -> bytes | None:
    """Return a face cut from its photo with a little margin as JPEG, or None when the photo can't be read."""
    photo = storage.local_copy(DATA_DIR / face_row[0]) if face_row else None
    image = cv2.imread(str(photo)) if photo else None

    if image is None:
        return None

    _, x, y, w, h = face_row
    height, width = image.shape[:2]
    left, top = max(0, int((x - w * FACE_CROP_MARGIN) * width)), max(0, int((y - h * FACE_CROP_MARGIN) * height))
    right, bottom = int((x + w * (1 + FACE_CROP_MARGIN)) * width), int((y + h * (1 + FACE_CROP_MARGIN)) * height)

    _, jpeg = cv2.imencode(".jpg", image[top:bottom, left:right])

    return jpeg.tobytes()
