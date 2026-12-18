-- Extend the existing self-only extras document with the latest native profile choices.
create or replace function app_private.store_native_extras(who uuid, info jsonb) returns void
language plpgsql set search_path='' as $$
declare field text; value jsonb; cleaned jsonb:='{}'; text_value text;
begin
  for field,value in select * from jsonb_each(info) loop
    if value='null'::jsonb then continue; end if;
    if field='height' and jsonb_typeof(value)='number' and value::text ~ '^[0-9]{3}$'
      and (value::text)::int between 130 and 220 then
      cleaned:=cleaned||jsonb_build_object(field,value);
    elsif field in ('drinking','smoking','exercise','pets','texting','weekend') and value #>> '{}' in ('none','sometimes','often') then
      cleaned:=cleaned||jsonb_build_object(field,value);
    elsif field='mbti' and jsonb_typeof(value)='string' and value #>> '{}' ~ '^[EI][NS][FT][JP]$' then
      cleaned:=cleaned||jsonb_build_object(field,value);
    elsif field='traits' and jsonb_typeof(value)='array' and jsonb_array_length(value)<=3
      and jsonb_array_length(value)=(select count(distinct id) from jsonb_array_elements_text(value) id)
      and not exists(select 1 from jsonb_array_elements_text(value) id where id not in
        ('lively','calm','funny','listener','shy','warm','honest','playful','planner','spontaneous','homebody','outgoing','foodie','curious')) then
      cleaned:=cleaned||jsonb_build_object(field,value);
    elsif field in ('school','major','job','friendsSay') and jsonb_typeof(value)='string' then
      text_value:=btrim(regexp_replace(normalize(value #>> '{}',NFC),'[[:space:]]+',' ','g'));
      if text_value='' then continue; end if;
      if char_length(text_value)>(case when field='friendsSay' then 60 else 30 end)
        or not app_private.v174_visible_text(text_value) or text_value ~ '[[:cntrl:]]' then
        raise exception using errcode='22023',message='Invalid optional profile field',detail='invalid_extras'; end if;
      cleaned:=cleaned||jsonb_build_object(field,text_value);
    else
      raise exception using errcode='22023',message='Invalid optional profile field',detail='invalid_extras';
    end if;
  end loop;
  if cleaned='{}'::jsonb then
    delete from app_private.native_profile_extras where account=who;
  else
    insert into app_private.native_profile_extras(account,details) values(who,cleaned)
    on conflict(account) do update set details=excluded.details;
  end if;
end $$;
revoke all on function app_private.store_native_extras(uuid,jsonb) from public,anon,authenticated,service_role;
