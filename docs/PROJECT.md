# Memory Glasses

Camera glasses that record what you see and hear, and an agent that answers any question about it: what a sign
said, who you talked to, what you were doing, where something was. Ask "what did the whiteboard say in
Tuesday's lecture?" or "who was at lunch?" and get an answer with the photos and speech it came from, or an
honest "I don't know".

![The glasses, rendered from the CAD model](../hardware/cad/renders/photoreal-v2-three-quarter.png)

## Purpose and goals

- **Answer any question about what you saw or heard**, with sources you can tap to check.
- **Say "I don't know"** when the memory doesn't hold the answer, instead of making one up.
- **Measure it**: evals show how often answers are right, whether the right fact was found, and what each answer
  costs.
- **Stay small enough to explain** in a class report.

The graded part is the LLM software: embeddings, structured output, tool calling and a judge model. An iPhone
app records and asks questions today. The glasses (an ESP32-S3 with a camera and a small display) send photos
to the phone over Bluetooth. Audio from the glasses comes next.

## System design

![System overview](images/system-overview.png)

1. The **glasses** or the **iPhone app** make a **recording**: photos (frames), audio and, on the phone, where it was
   in the room.
2. The **FastAPI server** (Python) runs the pipeline:
   - it keeps the frames that differ from each other;
   - an OpenAI model captions each one (a summary, objects and where they are, text it can read);
   - the audio becomes a timed transcript;
   - faces are matched to people, and rooms are worked out;
   - frames are grouped into scenes, things are linked across recordings, and summaries form one tree of events.
3. All of that is projected, with no model call, into small **facts**, each embedded with its context, in
   **Postgres with pgvector**.
4. The **agent** answers a question using five tools:
   - **search** finds facts by meaning and by exact words;
   - **timeline** lists what happened between two times;
   - **coverage** adds up what was recorded, and what wasn't;
   - **thing** follows one thing or person across recordings;
   - **nearby** finds what was seen near a spot in the same room.
5. A **judge model** grades answers to a set of test questions. Every model call logs its tokens and cost.

How one recording is processed:

![Processing a recording](images/processing-a-recording.png)

How a question is answered:

![Asking a question](images/asking-a-question.png)

## Data model (ERD)

![Data model](images/data-model.png)

- A **recording** has many **frames** and **speech lines**, and is split into **visits**: stretches of time at
  one **place**, or on the move. **location** keeps GPS points over time.
- A **place** has a name, an optional GPS circle and an optional phone map, and holds **rooms**. Each frame is
  placed in a room. Fields only the phone fills (ARKit positions and maps) are orange.
- Frames have **caption objects**, **caption texts** and **faces**. A **thing** is one object or person (each face
  belongs to a thing of kind person); each time it is seen is a **sighting**. A thing seen again is linked to the
  earlier one, never moved.
- Every summary is an **event** in one tree: a day holds recordings, a recording holds activities, and an activity
  holds its scenes and conversations.
- **Facts** are rebuilt from all of the above, each pointing at its event, and carry the embeddings search uses.
- **Chats** keep every **chat message** raw: the question, tool calls, tool results and the answer.
- **model_call** logs every model call and what made it; **job** tracks a recording while it processes.

## UX sketch

The iPhone app (SwiftUI) has four tabs:

```
┌──────────────┐  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐
│ Ask          │  │ Memories     │  │ World        │  │ Glasses      │
│              │  │ ● Record     │  │              │  │ Recording ◉  │
│ "Who was at  │  │ Today        │  │ Places       │  │ Sending, 12  │
│  lunch?"     │  │  ▢ Kitchen   │  │  ▢ Home      │  │ photos       │
│              │  │  ▢ Lecture   │  │  ▢ Campus    │  │ Camera       │
│ Sam and Alex │  │ Yesterday    │  │ Other        │  │ Display      │
│ [photo][said]│  │  ▢ Walk home │  │  ▢ Bus ride  │  │ People       │
│ follow-up…   │  │              │  │              │  │ Server, Stats│
└──────────────┘  └──────────────┘  └──────────────┘  └──────────────┘
```

Tapping a source opens its frame: the photo, nearby frames, what was said then, and the audio. A recording shows its
video, its path through the room from above, and the lidar room in 3D.

## Daily goals through the end of class

Parts 1–9 work: recording to frames, database, captions, speech, facts and search, agent, evals, API and the
iPhone app. The glasses already send photos. What's left:

| Day | Goal |
| --- | --- |
| Wed Nov 18 | Post this overview; set the display focus with the spacers and update the CAD |
| Thu Nov 19 | Glasses audio: record from the board's microphone |
| Fri Nov 20 | Send audio with the photos; the server joins them into one recording |
| Sat Nov 21 | Wear the glasses for a day of real moments; fix what breaks |
| Mon Nov 23 | Add eval questions from those moments: signs, people, conversations, places |
| Tue Nov 24 | Run the evals in every mode; compare agent and plain and record the costs |
| Wed Nov 25 | Improve the weakest kind of question found by the evals |
| Thu–Sat Nov 26–28 | Thanksgiving break: light work only, try the battery again |
| Mon Nov 30 | Show answers on the glasses' display |
| Tue Dec 1 | Re-run the evals; tag the release |
| Wed Dec 2 | Write the report: system design, ERD, eval results and costs |
| Thu Dec 3 | Finish the report; record a demo video |
| Fri Dec 4 | Rehearse the presentation |
| Mon Dec 7 – end of class | Present; final fixes from feedback |

## Code

- `server/`: Python with `uv`: pipeline, agent, evals and API.
- `app/`: the SwiftUI iPhone app.
- `firmware/glasses/`: Rust for the XIAO ESP32-S3 Sense.
- `firmware/protocol/`: the Bluetooth protocol, defined once in Rust.
- `hardware/`: CAD, print files, parts and wiring.
- `docs/`: this overview and the work log. The [README](../README.md) maps the code.
