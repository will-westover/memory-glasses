-- A day's fact belongs to the day's event, not to any one recording, and things have no aliases.

alter table fact alter column recording_id drop not null;

update fact set recording_id = null where kind = 'day';

alter table fact add constraint fact_belongs check (recording_id is not null or kind = 'day');

alter table thing drop column aliases;
