-- V17.3 (Workstream B): canonical Korean mobile normalization.
--
-- Previously normalize_contact_phone accepted 010… and +8210… but rejected
-- 8210… (no plus) and every legacy 011/016/017/018/019 number, while the
-- PortOne Edge Function passed 010… through unchanged. The duplicate
-- account digest therefore depended on which form a provider or a contact
-- entry happened to use. All accepted Korean mobile forms now map to one
-- canonical value (+82 + national number without the leading 0), matching
-- normalizeKoreanMobilePhone in pilot-verification/identity.ts.
-- Existing digests are unaffected: 010… already canonicalized to +8210…
-- and +8210… was already canonical. Non-Korean E.164 numbers keep their
-- previous behaviour for contact blocking.
create or replace function app_private.normalize_contact_phone(input text) returns text
language plpgsql immutable strict set search_path='' as $$
declare number text; national text;
begin
  if length(input)>48 or input !~ '^[0-9+ ().-]+$' then return null; end if;
  number:=regexp_replace(input,'[ ().-]','','g');
  national:=substring(number from '^(?:(?:\+82|0082|82)0?|0)(1[016789][0-9]{7,8})$');
  if national is not null then
    -- 010 numbers are 11 digits nationally (10 after the leading 0).
    if national like '10%' and length(national)<>10 then return null; end if;
    return '+82'||national;
  end if;
  if number ~ '^[+][1-9][0-9]{7,14}$' then return number; end if;
  return null;
end $$;
