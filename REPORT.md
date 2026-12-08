# Memory Glasses: final report

Camera glasses and an iPhone app that record my day. I can ask anything about it later, like who I talked to, what a
sign said, or what someone told me, and get a short answer with the photo and the moment it came from.

Time spent: about 62 hours ([work log](docs/LOG.md)).

![Demo: ask a question, tap the answer, and the recording plays with each spoken word highlighted](docs/report/demo.gif)

## Why this project is interesting to me

I took a year off school to work at Redo and met with over 650 customers about their inventory, often in their
warehouses. I kept forgetting the details: their accounting system, their printers, what they wanted. Asking again
looked like I wasn't listening. I wanted something that remembers for me. It also let me do hardware, an iPhone app,
a server and AI agents in one project.

## Diagrams

**Architecture.** The glasses send photos to the phone over Bluetooth, or Wi-Fi if that drops. Both upload straight
to Cloudflare R2. The server on Cloud Run processes recordings into Postgres with pgvector on Neon and answers
questions.

![Architecture](docs/report/architecture.png)

**What happens to a recording.** Keep only photos that show something new. Describe each one, recognize faces and
voices, and transcribe the audio. Split it into scenes, find the things in each scene, and link the same thing across
recordings. Group scenes into activities and days. Then build searchable facts with plain code, no extra model calls.

![What happens to a recording](docs/report/recording-flow.png)

**What happens to a question.** Figure out what time it's about. Search by meaning and keywords inside that time. An
agent with five tools digs further and cites every claim.

![What happens to a question](docs/report/question-flow.png)

**Data model.** Recordings, photos and speech lines. Things, and each time one is seen. A tree of events (day >
recording > activity > scene and conversation). Facts, the search index, rebuilt from all of that.

![Data model](docs/report/data-model.png)

## Goals

At the end I added goals. I write one in my own words, like "when I'm in my kitchen, remind me to do the dishes" or
"drink water with every meal", and every recording gets checked against it. The Goals tab shows each time it came up,
with the photo and whether I kept it. While I'm wearing the glasses, each new photo gets a quick look, and if a goal
applies right then, a reminder shows on the glasses display about 4 seconds later. That costs about a tenth of a cent
per photo.

## Does it integrate with AI?

Yes, four main ways:

- **Embeddings.** Every fact is embedded (text-embedding-3-small, halfvec in pgvector), and search merges that with
  Postgres keyword search. On my test questions, how often the first search found the facts the answer needed, and
  the right photo: keywords only 84% and 80%, meaning only 89% and 95%, both 89% and 98%.
- **Structured output.** Every step returns typed data: each photo's summary, objects and text, each scene's things,
  activities, the question's time window, and the answer.
- **Tool calling.** The agent can search again, read a timeline, follow one thing across recordings, look at what was
  nearby, or add up what was recorded. Up to five rounds.
- **LLM-as-judge.** A stronger model grades every answer to 133 test questions against an answer I wrote. Each
  question is asked twice. Right = 1, partly right = ½, wrong = 0. The agent scores 86% and the no-tools baseline 82%.
  The agent got 11 of 266 wrong, the baseline 20. Both said "I don't know" on all 14 questions about things never
  recorded. On the 34 questions that connect several moments, like what changed or how long something took, it's 77%
  vs 59%. Graded twice, the judge gives the same grade 95% of the time.

Faces (YuNet, SFace) and voices (Silero VAD, WeSpeaker) use small local models on the server.

| | |
| --- | --- |
| ![An answer with its sources](docs/report/answer.png) | ![The recording, with the spoken word highlighted](docs/report/recording.png) |

## How I used AI to build it

- **Claude Code** wrote most of the code: the Python server, the SwiftUI app and the Rust firmware. I set the
  architecture, the data model and the rules, reviewed the changes, and tested on real hardware.
- **Figma MCP.** I designed the system and data model on a FigJam board before coding, and kept the diagrams up to
  date.
- **Fast evals.** A full run of 532 graded answers takes about a minute and costs under a dollar, so I measured every
  change and kept it only if the score held. Two prompt ideas that sounded good got reverted.
- **Parallel agents** for big refactors: one agent per step, each reviewed before the next.

## What I learned

1. **Do the heavy work once.** Turning a recording into a clean structure once, then building facts from it with
   plain code, made answers faster, cheaper and easier to fix than having an agent connect the dots every time.
2. **Matching the same object is the hard part.** Models are good at saying what something is, not whether it's the
   one they saw before. "Red condiment container" and "black condiment container" look almost the same as embeddings,
   so matching by text merged the wrong things. Matching by where it sits in the room (lidar map, within 1.5 m) plus a
   photo check worked better. Every link can be undone, since a wrong merge is worse than a duplicate.
3. **Measure everything.** Logging every model call's cost and having fast evals turned guesses into numbers. More
   reasoning for the agent sounded good but only made it slower, so I reverted it.
4. **Most misses weren't search.** Of the agent's 63 answers that weren't fully right, 46 had the right facts but left
   details out, 9 came from a photo described wrong, and only 8 were search misses. Knowing where it fails tells you
   what to fix.

## Failover, scaling, performance, authentication and concurrency

- **Scaling.** Cloud Run scales with requests. Processing runs as separate Cloud Run jobs, so a long recording never
  slows answers. Neon is serverless Postgres and files are in R2. Uploads go straight to R2 and file requests
  redirect to short-lived R2 links, so little passes through the server. Hosting is free; only model calls cost money.
- **Performance.** About 4 seconds and $0.0004 per answer. HNSW vector indexes and a full-text index keep search fast.
  The time window and the embedding run in parallel. Answers stream as they're written. Photos load as thumbnails
  first and are cached on the phone.
- **Authentication.** Every API request needs the server token. The phone and glasses prove to each other they have
  it before photos, settings or firmware updates pass over Bluetooth.
- **Concurrency.** A connection pool serves requests. Captions run in parallel. A lock per recording stops two jobs
  from rebuilding the same one. The agent's model calls run alongside its database work.
- **Failover.** The glasses fall back to Wi-Fi when Bluetooth drops and keep photos until they're sent. Failed uploads
  and jobs can be retried from the app. Any recording can be reprocessed from its video. The schema only changes
  through numbered migrations.

## Privacy

The people in my recordings gave written consent. Recordings stay on my own account, and the images here are from a
public space station tour video, not my personal recordings.
