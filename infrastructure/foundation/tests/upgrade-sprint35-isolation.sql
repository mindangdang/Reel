-- The next suite checks global row counts, including rollback of failed writes.
-- Assert the handoff before it creates its own transactional fixture.
do $$
begin
  if exists (select from reel_private.user_account)
     or exists (select from reel_private.payment_obligation)
     or exists (select from reel_private.operation)
     or exists (select from reel_private.outbox)
     or exists (select from reel_private.receipt) then
    raise exception 'Sprint 3.5 upgrade leaked journey data into the full suite';
  end if;
end $$;
