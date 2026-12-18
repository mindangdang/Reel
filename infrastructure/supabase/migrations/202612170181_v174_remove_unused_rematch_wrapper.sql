-- V16 settlement and rematch already consume v16_reconsider_edges directly.
-- The retired boolean wrapper has no active database, job or client callers.
drop function app_private.v15_rematch_is_voluntary(uuid,uuid,timestamptz) restrict;
