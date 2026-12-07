# Project log

Hours are estimated from when work was committed each day.

| Date | What | Hours |
| --- | --- | --- |
| 11/9/2026 | Hardware | 5 |
| 11/10/2026 | Hardware | 5 |
| 11/11/2026 | Set up the project. Built recording to moment, the Postgres database, frame captions, speech-to-text, and facts with embeddings and search | 3 |
| 11/16/2026 | Built the agent with search and timeline tools, evals with a judge model, and the API. Wrote the iPhone app (Ask, Timeline, Stats, Glasses), saved chats and face matching. iPhone recording with positions, the lidar room in 3D, and recognising rooms across moments | 8 |
| 11/17/2026 | Paired the phone over Tailscale. Soldered the board; camera and display tests in Rust. Glasses send photos over the iPhone hotspot and become moments; display size setting | 9 |
| 11/18/2026 | Display setup in the app (focus pattern, size, position, mirror), recording switch. Project overview. Reworked the data model in FigJam (places, segments, raw chat messages) and designed a new way to answer questions. Moved hosting to Neon, Cloudflare R2 and Cloud Run. Chat and Timeline redesign. Glasses send photos over Bluetooth and update their firmware over it | 9 |
| 11/20/2026 | Code review fixes for late and misdated photos and stuck updates. Removed the local mode, moved recordings into the database, one Bluetooth protocol in Rust, eval questions by kind (42 questions). Reorganised the repo and rewrote the README | 3 |
| 11/22/2026 | Activities, conversations and days from each recording's scenes. The world model: things seen again are linked across recordings. Coverage tool for the agent, a fact for each recording, evals compared run to run | 5 |
| 11/23/2026 | Speaker names by voiceprint and the switch to gpt-transcribe. Spots on the lidar mesh, where things are now, and changes between visits. People and chats load page by page | 4 |
| 11/24/2026 | Record finds the nearby place map, retries replace failed attempts, and a fix for phone poses | 1 |
| 11/30/2026 | Recording page redesign: video on the page, what was said with one play button, and a summary at each point. Memories and Glasses tab cleanup, docs brought up to date | 3 |
| 12/2/2026 | App cleanup into shared parts and a theme, uploads kept until they arrive, search phrases, cited text you can tap, and the first final report | 2 |
| 12/4/2026 | Final eval numbers and judge agreement, agent and judge instructions tightened, unused routes removed, report diagrams | 3 |
| 12/5/2026 | Goals: written in your own words, checked against each recording, and live nudges on the glasses display. Report Goals section | 1 |
| 12/6/2026 - 12/7/2026 | Live listening with realtime speech, goals on and off, upload and processing progress on the Glasses tab, plainer report | 1 |
| **Total** | | **62** |
