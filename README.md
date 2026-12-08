# Memory Glasses

Camera glasses that record what you see and hear, and an agent that answers any question about it: what a sign
said, who you talked to, what you were doing, where something is. CS class final project; the final report is [REPORT.md](REPORT.md).

## Where things live

| Folder | What it is |
| --- | --- |
| [server/](server/) | Python. Turns recordings into searchable facts and answers questions. Runs on Cloud Run. |
| [app/](app/) | The SwiftUI iPhone app: Ask, Memories (with Record), Goals, and Glasses (with People, Places and Stats). |
| [firmware/glasses/](firmware/glasses/) | Rust for the glasses (XIAO ESP32-S3 Sense): camera, display, Bluetooth, Wi-Fi. |
| [firmware/protocol/](firmware/protocol/) | The Bluetooth protocol, defined once in Rust. Generates the app's constants. |
| [hardware/](hardware/) | CAD, print files, parts and wiring. Start at [hardware/README.md](hardware/README.md). |
| [docs/](docs/) | The class overview ([PROJECT.md](docs/PROJECT.md)) and the work log ([LOG.md](docs/LOG.md)). |

Inside `server/server/`, the same word means the same thing at every layer:

| Idea | The work | Its routes | Its tables |
| --- | --- | --- | --- |
| Recordings | [ingest/pipeline.py](server/server/ingest/pipeline.py), [ingest/](server/server/ingest/) | [api/recordings.py](server/server/api/recordings.py) | [db/recordings.py](server/server/db/recordings.py), [db/facts.py](server/server/db/facts.py) |
| Asking | [agent/](server/server/agent/), [agent/search.py](server/server/agent/search.py), [agent/chat.py](server/server/agent/chat.py) | [api/chats.py](server/server/api/chats.py) | [db/chats.py](server/server/db/chats.py), [db/costs.py](server/server/db/costs.py) |
| Glasses | [ingest/glasses.py](server/server/ingest/glasses.py) | [api/glasses.py](server/server/api/glasses.py) | [db/glasses_uploads.py](server/server/db/glasses_uploads.py) |
| Slow work | [jobs/jobs.py](server/server/jobs/jobs.py), [jobs/worker.py](server/server/jobs/worker.py) | [api/uploads.py](server/server/api/uploads.py) | [db/jobs.py](server/server/db/jobs.py) |
| Places and rooms | [ingest/places.py](server/server/ingest/places.py), [shared/gps.py](server/server/shared/gps.py) | [api/places.py](server/server/api/places.py) | [db/places.py](server/server/db/places.py) |
| People | [names.py](server/server/names.py), [ingest/faces.py](server/server/ingest/faces.py) | [api/people.py](server/server/api/people.py) | [db/people.py](server/server/db/people.py) |
| Goals | [ingest/goals.py](server/server/ingest/goals.py) | [api/goals.py](server/server/api/goals.py) | [db/goals.py](server/server/db/goals.py) |
| Files | [shared/storage.py](server/server/shared/storage.py), [shared/files.py](server/server/shared/files.py) | | Cloudflare R2 |
| Evals | [evals.py](server/server/evals.py), [evals/questions.json](server/evals/questions.json) | [api/settings.py](server/server/api/settings.py) (stats) | |

Inside `app/MemoryGlasses/`: `App/` starts the app and holds the tabs, `Networking/` talks to the server, `Models/`
holds what it sends, `Design/` and `Support/` are shared views and helpers, and each screen has a folder: `Ask/`,
`Memories/` (one recording in `Memories/Recording/`), `Goals/`, `World/` (places), `People/`, `Glasses/` and `Record/`. Each screen
keeps its data in a store (`ChatStore`, `MemoriesStore`, `GoalsStore`, `WorldStore`, `PeopleStore`).

## Quick start

1. Server: `cd server && uv sync`, then copy `.env.example` to `.env` and fill it in. The face and voice models go
   in `server/models/` (step 7 below and [ingest/faces.py](server/server/ingest/faces.py) name them).
2. `make test` runs the tests; `uv run ruff check . && uv run ruff format --check .` in `server/` checks the style.
3. `make evals` asks the test questions and grades the answers.
4. `make app` builds the iPhone app; open `app/MemoryGlasses.xcodeproj` in Xcode to run it on a phone. Its server
   and token come from `app/Config.xcconfig` and the ignored `app/Local.xcconfig`.
5. `make firmware` builds the glasses; copy `firmware/glasses/glasses.example.toml` to `glasses.toml` first.
6. `make deploy` builds the server and worker and deploys them to Cloud Run; `server/deploy/secrets.sh` copies the
   secrets from `server/.env` first.

## What happens to a photo

In short: photo → caption → faces, place and rooms → scenes and things → spots → links to earlier recordings →
changes → overview → activities, conversations and the day → facts, projected from all of that.

1. The glasses take a photo and send it over Bluetooth in pieces: [link.rs](firmware/glasses/src/link.rs), using
   the packets in [protocol](firmware/protocol/src/lib.rs).
2. The phone checks it and confirms: [GlassesLink.swift](app/MemoryGlasses/Glasses/GlassesLink.swift).
3. The phone uploads it to storage and tells the server:
   [FrameUploader.swift](app/MemoryGlasses/Glasses/FrameUploader.swift) to `POST /glasses/frames` in
   [api/glasses.py](server/server/api/glasses.py).
4. The server counts it in the `glasses_upload` table: [ingest/glasses.py](server/server/ingest/glasses.py).
5. When the upload ends, a worker job joins the photos into a video: `process_glasses` in
   [jobs/jobs.py](server/server/jobs/jobs.py).
6. The pipeline keeps the sharp frames, each with a small copy for lists ([ingest/thumbs.py](server/server/ingest/thumbs.py)), transcribes the speech, captions each frame (with the words spoken around
   it), finds faces and rooms, and builds the world model: [ingest/pipeline.py](server/server/ingest/pipeline.py). Every
   step after captions (steps 8 to 11) runs in order from
   [ingest/after_captions.py](server/server/ingest/after_captions.py). The result is a recording.
7. The audio becomes timed lines, each with a voiceprint: [ingest/transcript.py](server/server/ingest/transcript.py).
   Silero VAD finds the runs of speech, each run is transcribed on its own by `gpt-transcribe`
   (with `gpt-live-transcribe` when that hears nothing), and WeSpeaker gives each line a voiceprint:
   [ingest/speech.py](server/server/ingest/speech.py). The model files go in the ignored `server/models/`:
   `silero_vad.onnx` from github.com/snakers4/silero-vad and `voxceleb_resnet34_LM.onnx` from
   huggingface.co/Wespeaker/wespeaker-voxceleb-resnet34-LM.
8. Frames are grouped into scenes where the room changes, the photos stop looking alike, there is a gap or two
   minutes pass. One call writes the scene's title, what happened and what was said in each passage; a second lists
   each thing once and links it to earlier things in the same recording. People come from faces:
   [ingest/scenes.py](server/server/ingest/scenes.py), [ingest/world.py](server/server/ingest/world.py),
   [db/world.py](server/server/db/world.py).
9. In phone recordings with a lidar mesh, each thing's box is traced from the camera onto the mesh to give its spot
   in metres: [ingest/spots.py](server/server/ingest/spots.py). One text call then picks the new things that could be
   recognised again. A thing with a spot is matched, by one text call, to an earlier thing of the same kind within
   1.5 m on the same room map; each of the others is compared with the closest-reading earlier things at the same
   place (anywhere, if the place is unknown) by a vision check of the two photo crops. It links only when certain and
   no other candidate could be it; a link never moves anything, so it can be undone:
   [ingest/link/](server/server/ingest/link/) (`recognisable.py`, `nearby.py`, `photos.py`, run by `things.py`).
   Each thing seen again is compared with the last time it was seen; if it moved or its state changed, one sentence
   is kept on that sighting, here and in later recordings that saw it: [ingest/changes.py](server/server/ingest/changes.py).
10. The recording gets a title and overview ([ingest/overview.py](server/server/ingest/overview.py)), scenes are
    grouped into activities (each marks the few words that carry its point) and passages into conversations, and
    the day's summary is rewritten from its activities:
    [ingest/activities.py](server/server/ingest/activities.py). Each summary is an event in one tree (day, recording,
    activity, then scenes and conversations, and passages under scenes): [db/world.py](server/server/db/world.py).
11. Facts, the search index, are projected from all of this with no model call: one per frame, speech passage,
    passage summary, scene, thing and person in a scene, text, change, conversation, activity and recording, each
    pointing at its photos and event, and one per day pointing at its day event; a thing's fact says the room it was
    seen from ([ingest/facts.py](server/server/ingest/facts.py)). Renames and merges change the stored rows and
    project again; only text that changed is embedded again.
12. Goals are checked as soon as the scenes exist, before linking: one text call finds where each goal mattered, from
    the scenes, the things seen in them and what was said, and whether it was kept
    ([ingest/goals.py](server/server/ingest/goals.py)). A new or reworded goal is checked over every recording in the
    background.

A recording made in the app skips steps 1 to 5: it stays on the phone until it has uploaded straight to storage
([RecordingQueue.swift](app/MemoryGlasses/Record/RecordingQueue.swift),
[API+Uploads.swift](app/MemoryGlasses/Networking/API+Uploads.swift)) and the pipeline runs on it.

While the glasses send photos through the phone, each fresh photo also gets a quick look for the goals: the phone
posts it to `POST /glasses/look` ([api/glasses.py](server/server/api/glasses.py)), one cheap call describes it and a
second decides from the last minute whether a goal calls for a nudge ([live.py](server/server/live.py)), and the phone
writes the nudge to the glasses ([GlassesLink+Nudges.swift](app/MemoryGlasses/Glasses/GlassesLink+Nudges.swift)),
which show it for 10 seconds. While that recording runs, the phone also listens: it streams the sound over a WebSocket,
`/glasses/listen` ([LiveListener.swift](app/MemoryGlasses/Glasses/LiveListener.swift)), the server relays it to OpenAI's
realtime transcription, and each finished sentence joins the same check, so something said can bring a nudge too.

The sound comes from the glasses' own microphone ([microphone.rs](firmware/glasses/src/microphone.rs)): 16 kHz,
squeezed to 4 bits a sample and sent over Bluetooth in 20 ms packets (`audio` in the protocol). The phone uses the
glasses' sound for listening, falling back to its own microphone when none arrives, and saves it in 30-second files
([GlassesAudio.swift](app/MemoryGlasses/Glasses/GlassesAudio.swift)) that go to R2 through `POST /glasses/audio`.
When the upload is processed, its sound is laid under each part's video at the time it was heard, so it is
transcribed like any recording's audio.
A goal can be turned off; then it neither nudges nor is checked on new recordings.

## What happens to a question

1. You type it in the app: [ChatView.swift](app/MemoryGlasses/Ask/ChatView.swift).
2. The app posts it and reads the answer as it streams: [ChatStore.swift](app/MemoryGlasses/Ask/ChatStore.swift)
   to `POST /conversations/{id}/ask/stream` in [api/chats.py](server/server/api/chats.py).
3. The question is searched straight away: while it is embedded, one call works out its time and writes a few
   search phrases worded like the facts. Search looks in that time first, finds facts by meaning and by keyword for
   the question and each phrase, merges them, and keeps one fact per thing per scene, skipping things in a scene
   described in nearly the same words:
   [agent/search.py](server/server/agent/search.py), [agent/when.py](server/server/agent/when.py).
4. The agent answers from those facts, or calls tools (search, timeline, coverage, thing, nearby) until it can;
   every fact it reads names its recording. The prompt is in [agent/prompt.py](server/server/agent/prompt.py), the
   tools in [agent/tools.py](server/server/agent/tools.py) and the loop in [agent/loop.py](server/server/agent/loop.py).
5. The agent writes the answer with a `[1]` marker after each claim, and its sources are the facts those markers
   name; the raw messages and the cost of every model call are saved: [db/chats.py](server/server/db/chats.py).
6. Tapping a source opens that recording in Memories at that photo: [RecordingView.swift](app/MemoryGlasses/Memories/Recording/RecordingView.swift).

## Commands

Run `make` to list them.

| Command | What it does |
| --- | --- |
| `make test` | Run the server tests |
| `make evals` | Ask the dev questions; a judge grades each answer correct, partial, wrong or unclear (about a minute) |
| `make evals ARGS="--set all --mode both"` | Every question, agent and plain baseline; add `--repeat 2` before a decision |
| `make evals ARGS="--check-judge RUN"` | Grade a saved run again several ways and report how often the judge agrees with itself |
| `make evals ARGS="--regrade RUN"` | Grade a saved run's answers again and save it as a new run |
| `make recall` | Check whether the first search finds each question's evidence and photos, by kind (seconds) |
| `make recordings` | List the recordings |
| `make app` | Build the iPhone app for the Simulator |
| `make protocol` | Test the Bluetooth protocol and check the app against it |
| `make firmware` | Build the glasses firmware |
| `make flash` | Build the firmware and flash it over USB |
| `make publish` | Publish the firmware so the glasses update themselves |
| `make deploy` | Build the server and deploy it to Cloud Run |

Everything else on the server runs from `server/` as `uv run python -m server.<module>`, for example
`server.agent "what did the sign say?"`, `server.agent.search "sign"`, `server.ingest.pipeline video.mov`,
`server.ingest.places list`, `server.ingest.facts --all`, `server.ingest.after_captions --narratives`,
`server.ingest.goals --goal 3`,
`server.names list`. `--help` lists each one's options.

## More

- The diagrams: [FigJam board](https://www.figma.com/board/io53Tnf7YwhP0FyOC8mVFf).
- Goals, the words used (recording, frame, scene, visit, place) and the rules the code follows: [CLAUDE.md](CLAUDE.md).
