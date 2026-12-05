"""The HTTP API the iPhone app talks to."""

from fastapi import Depends, FastAPI

from server.api import chats, glasses, goals, recordings, people, places, settings, uploads
from server.api.shared import check_token

app = FastAPI(title="Memory Glasses", dependencies=[Depends(check_token)])

for part in (recordings, uploads, glasses, places, goals, chats, people, settings):
    app.include_router(part.router)
