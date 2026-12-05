create table goal (
    id         bigint generated always as identity primary key,
    text       text not null,
    created_at timestamptz not null default now(),
    checked_at timestamptz
);

create table goal_moment (
    id           bigint generated always as identity primary key,
    goal_id      bigint not null references goal (id) on delete cascade,
    recording_id text not null references recording (id) on delete cascade,
    frame_id     bigint references frame (id) on delete set null,
    start_at     timestamptz not null,
    end_at       timestamptz not null,
    kept         boolean,
    note         text not null
);

create index goal_moment_goal on goal_moment (goal_id, start_at desc);
create index goal_moment_recording on goal_moment (recording_id);
