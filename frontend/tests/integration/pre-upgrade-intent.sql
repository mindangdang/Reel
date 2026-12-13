-- Historical V13.1 source row. The V13.1 insert trigger mirrors it to the current model.
insert into app_private.meeting_intents(user_id,intensity,activity,scope,starts_at,ends_at,updated_at)
values('10000000-0000-4000-8000-000000000002',2,'coffee','met',statement_timestamp(),
  statement_timestamp()+interval '1 day',statement_timestamp());
