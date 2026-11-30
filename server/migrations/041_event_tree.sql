-- Every summary is an event in one tree: day, recording, activity, then scenes and conversations.

insert into event (recording_id, level, start_at, end_at, title, summary)
select r.id, 'recording', r.started_at, r.started_at + make_interval(secs => coalesce(r.duration_seconds, 0)),
       r.title, r.overview
  from recording r
 where (r.title is not null or r.overview is not null)
   and not exists (select 1 from event e where e.recording_id = r.id and e.level = 'recording');

update event e set parent_id = root.id
  from event root
 where root.recording_id = e.recording_id and root.level = 'recording'
   and e.level in ('scene', 'activity') and e.parent_id is null;

do $$
declare
    talk record;
    made bigint;
begin
    for talk in
        select f.id, f.recording_id, f.at as start_at,
               f.at + make_interval(secs => f.end_offset_seconds - f.offset_seconds) as end_at,
               regexp_replace(f.text, '^Conversation: ', '') as summary
          from fact f
         where f.kind = 'conversation' and f.event_id is null
    loop
        insert into event (recording_id, level, parent_id, start_at, end_at, summary)
        values (
            talk.recording_id, 'conversation',
            coalesce(
                (select a.id from event a
                  where a.recording_id = talk.recording_id and a.level = 'activity'
                    and a.start_at <= talk.end_at and a.end_at >= talk.start_at
                  order by least(a.end_at, talk.end_at) - greatest(a.start_at, talk.start_at) desc limit 1),
                (select r.id from event r where r.recording_id = talk.recording_id and r.level = 'recording')
            ),
            talk.start_at, talk.end_at, talk.summary
        )
        returning id into made;

        update fact set event_id = made where id = talk.id;
    end loop;
end $$;

update event e set parent_id = (
    select d.id from event d join event a on a.start_at between d.start_at and d.end_at
     where d.level = 'day' and a.level = 'activity' and a.recording_id = e.recording_id
     order by a.start_at limit 1
)
 where e.level = 'recording' and e.parent_id is null;

update fact f set event_id = e.id
  from event e
 where e.recording_id = f.recording_id and e.level = 'recording' and f.kind = 'recording' and f.event_id is null;
