# Memory Glasses

Camera glasses that record what the wearer sees and hears, and an agent that answers any question about it:
what a sign said, who they talked to, what they were doing, where something is. CS class final project.

## Goals

- Create really robust and cool glasses / phone app that answers questions about your day

## Shape

Recording -> kept frames and audio -> captions and transcript -> small facts, each embedded with its context,
in Postgres (pgvector) -> agent with search tools -> judge and cost log. An iPhone app sits on top, and the glasses
send it photos.

Words: a **recording** is everything captured from start to finish; a **frame** is one photo kept from it, and its
**caption** is what the model wrote about it, with **caption objects** and **caption texts**; the sound becomes
**speech lines**; a **scene** is a run of frames that belong together; every summary the model writes is an
**event** in one tree: a **day** holds **recordings**, a recording holds **activities**, and an activity holds its
scenes and **conversations**, and a scene holds what was said in each **passage** of speech (`event.level`,
`event.parent_id`); a **fact** is one searchable line with a start, an end and the frames it covers, pointing at its
event; a **thing** is one object or person (a person is a thing of kind `person`, which their faces and speech lines
point at), and each time it is seen is a **sighting**; a **visit** is the part of a recording at one **place**, or on the
move; a **room** is a part of a place; a **glasses upload** is the photos arriving from the glasses before they
become recordings; a **goal** is something the wearer wants to do or change, in their own words, and each place in a
recording where it mattered is a **goal moment**. Chats are stored as **chats** of raw **chat messages**; every model
call is a **model_call**, linked to the chat message or frame it was for. The API and the app still say moments (`/moments`, `moment_id`) and
conversations (`/conversations`), and the glasses say recordings (`/glasses/recordings/{id}/end`).

Where things live, what happens to a photo and to a question, and the commands (`make`) are in `README.md`. Keep
it true when files move.

## Build plan

Each part runs by itself and ends with something to look at.

1. **Recording to frames** (done): a video becomes kept frames and audio.
2. **Database** (done): recordings and frames stored in Postgres.
3. **Captions** (done): each frame gets a summary, objects with where each one is, and text seen.
4. **Speech-to-text** (done): the audio becomes timed transcript lines.
5. **Facts and search** (done): captions and speech become facts and summaries, and search finds them.
6. **Agent** (done): an answer with its sources, from five tools (search, timeline, coverage, thing,
   nearby). `--plain` is one search and one call, the baseline the evals compare it with.
7. **Evals** (done): every test question in each mode, graded by a judge model, scored per kind of question.
8. **API** (done): FastAPI in `server/api/`, one file per area. Answers stream as server-sent events.
9. **iPhone app** (done): Ask, Memories (with Record), Goals, and Glasses (with People, Places and Stats).
10. **Glasses firmware** (photos work; sound is built, not yet tried on the glasses): photos and sound go to the phone over Bluetooth, with Wi-Fi as the
    fallback; firmware updates arrive over Bluetooth. They run on USB-C power; the battery isn't working yet.
11. **Goals** (done): each goal is checked against every recording when it is processed, and live: each fresh photo
    from the glasses gets a quick look, and a goal that applies right now becomes a nudge on the glasses display.

## Constraints

- These are general-purpose memory glasses. Don't slant prompts, code, examples or docs toward finding lost
  items; that is one kind of question among many.
- Build one part at a time, and show the user something that runs before starting the next.
- Models come from OpenAI. The key is in `server/.env`. Log the tokens and cost of every call.
- `data/` and `.env` are personal and never committed.
- Server is Python with `uv`, the app is Swift, the firmware is Rust.
- Code lives at the top level and everything physical lives in `hardware/`. Fusion's Scripts folder links
  into `hardware/cad/fusion/`, so don't move it.
- Inside functions, put a blank line between groups of lines that do different jobs.
- No comments in code. Docstrings are one short line.
- Avoid fixed lists and hard categories for what the model describes; let it use its own words.
- Tests only for tricky logic. The evals are the test for anything that calls a model.
- Git: work on `main`, commit freely, tag `part-N` when a part works. No branches, pull requests or CI.

Everything else is your call.

## Good to know

- There is no local server mode. The server runs on Cloud Run (project `memory-glasses-2611`, `us-west1`), the
  database is Neon and files are in Cloudflare R2; `data/` is a working copy that fills itself as files are needed.
  The Mac runs the command-line steps against the same database and bucket, so they act on real data.
- The server runs in the owner's time zone (`TIME_ZONE` in `server/deploy/deploy.sh`, Mountain by default), so answers
  give local times.
- It is meant to cost $0 apart from OpenAI. Model prices are in `server/prices.json`; a model with no price there
  is refused before any call.
- New tables go in a new numbered file in `server/migrations/`; they are applied on the next connection.
- Few bytes pass through the server: file requests redirect to short-lived R2 links, the app and the glasses
  upload straight to R2, and captions give OpenAI an R2 link.
- A glasses upload ends only when the phone or glasses say so (`POST /glasses/recordings/{id}/end`); nothing
  checks for ones that went quiet. The first photo of a newer upload also ends any older one still open. Photos that
  arrive later start a new part. Photos are filed by when they were taken, not when they arrived. When it is
  processed, an upload is split into separate recordings wherever no photo came for 10 minutes.
- Live nudges: the phone sends each fresh glasses photo to `POST /glasses/look`, one at a time (photos that arrive
  while one is being looked at are skipped), and writes any nudge to the glasses. No goals, no calls; a goal nudged in
  the last 10 minutes is left out. Only photos sent through the phone get nudges, not ones sent over Wi-Fi. While a
  glasses recording runs, the phone streams the glasses' sound (its own microphone if none arrives) to the
  `/glasses/listen` WebSocket, relayed to realtime transcription; only the text is kept, for a day. The glasses' sound
  is also saved and laid under the recording's video, and only comes through the phone, not over Wi-Fi. A goal that is off neither nudges nor is checked.
- Each scene is told the things seen earlier in the same rooms and in the scene just before, not the whole
  recording, so long recordings stay fast.
- Scenes are split by code where the room changes, the photos stop looking alike, there is a 30 s gap or two minutes
  pass. A fact covers a stretch (`fact.end_offset_seconds`, and `fact_frame` for the photos).
- Facts say where with the place the recording is filed at, else the named GPS place it started in. A day's fact
  belongs to the day's event, not to a recording; its sources show the day's first recording. Deleting a day's last
  recording deletes the day.
- A thing seen again at the same place is linked to the earlier one (`thing.merged_into`), never moved, so a link can
  be undone; merging two people links them the same way, and queries follow the link. Running everything after
  captions again (`server/server/ingest/after_captions.py`) makes a recording's things again and links them afresh.
- The phone keeps a place-level location trail only while a glasses or in-app recording is running (not while the
  app is merely open); points go to `phone_location`, and a recording with no location of its own takes the points
  from while it ran.
- A recording is filed at the place the phone's map recognised, else the place whose frames look most alike (average
  embedding at least 0.75); for now each recording is one visit. Rooms come from one model call per recording, then a
  vote of frames within 1.5 m.
- Everything a model writes is stored in the structure (events, things, sightings) first; facts are only a projection
  of it (`project_facts` in `server/server/ingest/facts.py`), written again with no model call and embedding only
  text that changed. Renaming a person swaps the name in what the model wrote (`server/server/names.py`); renaming a
  room or place needs nothing swapped. Either way the affected recordings' facts are projected again; only naming
  someone for the first time builds their recordings again with the model.
- A recording can be reprocessed at another frames per minute from its kept video; frames are named by their time,
  so ones that already exist keep their captions.
- Recording in the app needs a real iPhone; the Simulator has no camera tracking.
- The Bluetooth protocol is defined once, in `firmware/protocol`. Change it there and run `make protocol`; never
  edit the generated `GlassesProtocol.swift`. Phone and glasses prove to each other that they hold the server token
  before photos, settings or updates pass.
- Glasses Wi-Fi name, password, server and token go in the ignored `firmware/glasses/glasses.toml`; the app's
  token goes in the ignored `app/Local.xcconfig`. Install a new app before publishing firmware that changes the
  protocol.
- Evals: each question has a kind and its file names the recordings it is about. Personal questions live in the
  ignored `data/evals/`.
- Faces use OpenCV's YuNet and SFace models in the ignored `server/models/`. The user has written consent from
  the people recorded.
- Two local models are the exceptions to "models come from OpenAI": faces (above) and voices. Silero VAD and
  WeSpeaker run on the CPU from `server/models/`, to split speech and to name speakers by their voiceprint.
- Test clips are in the ignored `data/samples/`. The user's recordings are real data on their own account; don't
  add test users or fake data.
