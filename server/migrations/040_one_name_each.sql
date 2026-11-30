-- One name for each idea: glasses uploads, recordings, visits, speech lines, caption objects and texts, chats,
-- scenes, things and events.

alter table recording rename to glasses_upload;
alter index if exists recording_pkey rename to glasses_upload_pkey;
alter index if exists recording_base rename to glasses_upload_base;

drop index if exists job_recording;
update job set task = (task - 'recording') || jsonb_build_object('glasses_upload', task -> 'recording') where task ? 'recording';
update job set task = (task - 'moment_id') || jsonb_build_object('recording_id', task -> 'moment_id') where task ? 'moment_id';
update job set task = (task - 'moment_ids') || jsonb_build_object('recording_ids', task -> 'moment_ids') where task ? 'moment_ids';
create unique index job_glasses_upload on job ((task ->> 'glasses_upload')) where task ->> 'glasses_upload' is not null;

drop view frame_segment;

alter table moment rename to recording;
alter index if exists session_pkey rename to recording_pkey;

alter table frame rename column moment_id to recording_id;
alter table fact rename column moment_id to recording_id;
alter table episode rename column moment_id to recording_id;
alter table location rename column moment_id to recording_id;
alter table job rename column moment_id to recording_id;
alter table audio_segment rename column moment_id to recording_id;
alter table segment rename column moment_id to recording_id;
alter index if exists frame_moment_time rename to frame_recording_time;
alter index if exists fact_moment rename to fact_recording;
alter index if exists location_moment rename to location_recording;

alter table audio_segment rename to speech_line;
alter index if exists audio_segment_pkey rename to speech_line_pkey;
alter index if exists audio_segment_moment_time rename to speech_line_recording_time;
alter index if exists audio_segment_person rename to speech_line_person;
alter sequence if exists audio_segment_id_seq rename to speech_line_id_seq;

alter table segment rename to visit;
alter index if exists segment_pkey rename to visit_pkey;
alter index if exists segment_moment rename to visit_recording;
alter sequence if exists segment_id_seq rename to visit_id_seq;

create view frame_visit as
select f.id as frame_id, v.id as visit_id, v.place_id, v.in_place_map
  from frame f
  join visit v on v.recording_id = f.recording_id and f.captured_at between v.start_at and v.end_at;

alter table frame_object rename to caption_object;
alter index if exists frame_object_frame rename to caption_object_frame;
alter index if exists frame_object_name rename to caption_object_name;

alter table frame_text rename to caption_text;
alter index if exists frame_text_frame rename to caption_text_frame;

alter table conversation rename to chat;
alter index if exists conversation_pkey rename to chat_pkey;
alter index if exists conversation_title_trigram rename to chat_title_trigram;

alter table message rename to chat_message;
alter table chat_message rename column conversation_id to chat_id;
alter index if exists message_pkey rename to chat_message_pkey;
alter index if exists message_conversation rename to chat_message_chat;
alter index if exists message_text_trigram rename to chat_message_text_trigram;

alter table model_call rename column message_id to chat_message_id;
alter index if exists model_call_message rename to model_call_chat_message;

update fact set kind = 'scene' where kind = 'summary';

alter table entity rename to thing;
alter table sighting rename column entity_id to thing_id;
alter table fact rename column entity_id to thing_id;
alter index if exists entity_pkey rename to thing_pkey;
alter index if exists entity_crop_frame rename to thing_crop_frame;
alter index if exists entity_embedding rename to thing_embedding;
alter index if exists entity_merged_into rename to thing_merged_into;
alter index if exists entity_person rename to thing_person;
alter index if exists fact_entity rename to fact_thing;
alter index if exists sighting_entity rename to sighting_thing;
alter sequence if exists entity_id_seq rename to thing_id_seq;

alter table episode rename to event;
alter table sighting rename column episode_id to event_id;
alter table fact rename column episode_id to event_id;
alter index if exists episode_pkey rename to event_pkey;
alter index if exists episode_moment rename to event_recording;
alter index if exists episode_day rename to event_day;
alter index if exists episode_level_start rename to event_level_start;
alter index if exists episode_parent rename to event_parent;
alter index if exists fact_episode rename to fact_event;
alter index if exists sighting_episode rename to sighting_event;
alter sequence if exists episode_id_seq rename to event_id_seq;
