create table live_photo (
    id         bigint generated always as identity primary key,
    image_path text not null unique,
    taken_at   timestamptz not null default now(),
    summary    text not null,
    things     text[] not null default '{}'
);

create index live_photo_taken on live_photo (taken_at desc);

create table nudge (
    id      bigint generated always as identity primary key,
    goal_id bigint not null references goal (id) on delete cascade,
    at      timestamptz not null default now(),
    lines   text[] not null
);

create index nudge_goal on nudge (goal_id, at desc);
