-- Everything a model writes lives in the structure, so facts can be rebuilt from it: what a thing was called in each
-- scene and what changed about it go on its sightings, what was said in a passage is a 'passage' event under its
-- scene, and scene summaries lose the room and place the search index adds.

alter table sighting add column name text;
alter table sighting add column change text;

update sighting s set name = split_part(f.text, ': ', 1)
  from fact f join fact_frame ff on ff.fact_id = f.id
 where f.kind = 'object' and f.thing_id = s.thing_id and ff.frame_id = s.frame_id
   and f.event_id is not distinct from s.event_id
   and (coalesce(s.details, '') = '' or strpos(f.text, ' ' || rtrim(s.details, '.') || '.') > 0);

update sighting s set change = f.text
  from fact f join fact_frame ff on ff.fact_id = f.id
 where f.kind = 'change' and f.thing_id = s.thing_id and ff.frame_id = s.frame_id;

update event set summary = regexp_replace(summary, '(\s+(Room:|At) [^.]+\.)+$', '') where level = 'scene';

insert into event (recording_id, level, parent_id, start_at, end_at, summary)
select f.recording_id, 'passage', f.event_id, f.at,
       f.at + make_interval(secs => f.end_offset_seconds - f.offset_seconds),
       regexp_replace(f.text, '\s+At [^.]+\.$', '')
  from fact f
 where f.kind = 'said';
