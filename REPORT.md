# Memory Glasses: final report

Camera glasses and an iPhone app that remember what I see and hear, and an agent that answers any question about it:
who I talked to, what a sign said, what was on a counter, what someone told me. Ask in plain words and get a short
answer with the photos and the moment in the recording it came from.

![Demo: ask a question, tap the answer, and the recording plays with each spoken word highlighted](docs/report/demo.gif)

## Why this project is interesting to me

I took a year off school to work at Redo, where I met with over 650 customers about how they manage their inventory,
often walking through their warehouses. I kept losing the specifics, like which accounting system they used, which
printers, and what features they wanted, and asking again made it look like I hadn't been listening. I wanted a
second brain that remembers the details for me. Building it also let me work on hardware, an iPhone app, a cloud
server, and AI agents all in one project.

## Diagrams

**Architecture.** The glasses send photos to the phone over Bluetooth (Wi-Fi as a fallback). The phone and glasses
upload straight to Cloudflare R2. The server on Cloud Run processes recordings into Postgres with pgvector on Neon,
and answers questions.

![Architecture](docs/report/architecture.png)

**What happens to a recording.** Keep only photos that show something new, describe each one, recognize faces and
voices, transcribe speech, split it into scenes, find the things in each scene and link the same thing across
recordings, group scenes into activities and days, then build searchable facts with no extra model calls.

![What happens to a recording](docs/report/recording-flow.png)

**What happens to a question.** Work out the time it's about, search by meaning and keyword inside that time, then let
an agent with five tools dig further and answer with every claim tied to its source.

![What happens to a question](docs/report/question-flow.png)

**Data model.** Raw recordings, photos and speech lines; things and each sighting of them; a tree of events
(day > recording > activity > scene and conversation); and facts, the search index rebuilt from all of that.

![Data model](docs/report/data-model.png)

## Goals

Toward the end I added goals. I write one in my own words, like "when I'm in my kitchen, remind me to do the dishes"
or "drink water with every meal", and every recording gets checked against it. The Goals tab shows each time a goal
came up, with the photo and whether I kept it. While I'm wearing the glasses, each new photo also gets a quick look,
and if a goal applies right then, a short reminder shows up on the glasses display about 4 seconds later, for about a
tenth of a cent per photo.

## Does it integrate with AI?

Yes, in four main ways:

- **Embeddings** make memories findable by meaning. Every fact is embedded (text-embedding-3-small, stored as halfvec
  in pgvector), and search merges the embedding ranking with Postgres keyword search. On my test questions, the first
  search brought back the facts the answer needed 84% of the time and the right photo 80% with keywords alone; 89% and
  95% by meaning alone; and 89% and 98% with both.
- **Structured output** for every processing step: each photo's summary, objects and text; each scene's things;
  activities; the question's time window; and the answer.
- **Tool calling**: the answering agent can search again, read a timeline, follow one thing across recordings, look at
  what was nearby, or add up what was recorded, for up to five rounds.
- **LLM-as-judge**: a stronger model grades every answer to 133 test questions about my recordings, each asked
  twice, against an answer I wrote and the facts it cited. Right counts 1, partly right ½ and wrong 0. The agent
  scores 86%, against 82% for a baseline with one search and no tools, and gets 11 of 266 answers wrong against 20.
  Both always say "I don't know" for the 14 questions about things never recorded. The agent helps most on the 34
  questions that connect several moments, like what changed or how long something took: 77% against 59%. Graded
  twice, the judge gives the same grade 95% of the time.

Faces (YuNet and SFace) and voices (Silero VAD and WeSpeaker) are recognized by small local models on the server.

| | |
| --- | --- |
| ![An answer with its sources](docs/report/answer.png) | ![The recording, with the spoken word highlighted](docs/report/recording.png) |

## How I used AI to build it

- **Claude Code** wrote most of the code from my direction: the Python server, the SwiftUI app and the Rust firmware.
  I set the architecture, the data model and the rules (simple code, no hard-coded categories), reviewed changes,
  and tested on real hardware.
- **The Figma MCP** let me design the system and the data model on a FigJam board before writing code, and keep the
  diagrams in sync as the design changed.
- **Fast evals as the safety net.** A full run of 532 graded answers (both modes, twice over) takes about a minute
  and costs under a dollar, so every change to prompts, search or the data model was measured, and kept only if the
  score held. Two prompt ideas that sounded good were reverted because the numbers got worse.
- **Parallel agents** for big refactors: one agent per step, each reviewed before the next.

## What I learned

1. **Do the expensive understanding once.** Processing a recording into a clean structure (things, sightings, a tree
   of events) and building search facts from it with plain code made answers faster, cheaper and easier to fix than
   having an agent connect the dots on every question.
2. **Recognizing the same object is the hard part.** Models are great at saying what something is, not whether it's
   the same one seen before. "Red" and "black condiment container" look almost identical as text embeddings, so
   matching by text merged the wrong things. Matching by position in the room (lidar map, within 1.5 m) plus a photo
   check worked better, and every link can be undone because a wrong merge is worse than a duplicate.
3. **Measure everything.** Logging every model call's tokens and cost, and having fast evals, turned guesses into
   numbers. Ideas that sounded good, like giving the agent more reasoning, made answers slower without making them better,
   and got reverted.
4. **Most mistakes weren't search misses.** Of the agent's 63 answers in the final run that weren't fully right, 46
   had the right facts but left details out, 9 came from a photo described wrongly, and only 8 were search misses. Knowing where
   things fail tells you what to fix.

## Failover, scaling, performance, authentication and concurrency

- **Scaling.** The server runs on Cloud Run and scales with requests; processing runs as separate Cloud Run jobs, so a
  long recording never slows answers. Postgres is Neon (serverless) and files are in R2. Few bytes pass through the
  server: the app and glasses upload straight to R2, and file requests redirect to short-lived R2 links. It costs $0 to
  host; the only cost is model calls.
- **Performance.** About 4 seconds and $0.0004 per answer. HNSW vector indexes on halfvec embeddings and a
  full-text index keep search fast; the time window and the embedding run in parallel; answers stream to the app as
  they're written; photos load as thumbnails first and are cached on the phone.
- **Authentication.** Every API request needs the server token. The phone and glasses prove to each other that they
  hold the token before photos, settings or firmware updates pass over Bluetooth.
- **Concurrency.** A connection pool serves requests; photo captions run in parallel; a per-recording advisory lock
  stops two jobs from rebuilding the same recording at once; and the agent's model calls run alongside its database
  work instead of waiting on each other.
- **Failover.** The glasses fall back to Wi-Fi when Bluetooth is lost and keep photos until they're sent; failed
  uploads and processing jobs can be retried from the app; a recording can be reprocessed from its kept video at any
  time; the database schema changes only through numbered migrations.

## Privacy

The people in my recordings gave written consent. Recordings stay on my own account, and the images here use a
public space station tour video rather than my personal recordings.
