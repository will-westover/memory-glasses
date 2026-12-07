create table live_speech (
    id      bigint generated always as identity primary key,
    said_at timestamptz not null default now(),
    text    text not null
);

create index live_speech_said on live_speech (said_at desc);
