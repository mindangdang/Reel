-- The retired map search has no callers. Contextual discovery uses the existing
-- activity and relationship APIs; invitation checks still reuse shared eligibility.
drop function public.friend_discovery(text,jsonb);
