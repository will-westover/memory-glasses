-- A person is a thing of kind person: its name is the person's name (none until you give one), faces and speech lines
-- point at it, and merging two people links one thing to the other like any other thing.

alter table thing alter column name drop not null;

insert into thing (kind, name, person_id, created_at)
select 'person', p.name, p.id, p.created_at
  from person p
 where not exists (select 1 from thing t where t.person_id = p.id);

update thing t set name = p.name from person p where p.id = t.person_id and t.name is distinct from p.name;

alter table face add column thing_id bigint references thing (id) on delete cascade;
update face f set thing_id = t.id from thing t where t.person_id = f.person_id;
alter table face alter column thing_id set not null;
create index face_thing on face (thing_id);

alter table speech_line add column thing_id bigint references thing (id) on delete set null;
update speech_line a set thing_id = t.id from thing t where t.person_id = a.person_id;
create index speech_line_thing on speech_line (thing_id) where thing_id is not null;

alter table face drop column person_id;
alter table speech_line drop column person_id;
alter table thing drop column person_id;
drop table person;
