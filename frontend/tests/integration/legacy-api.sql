-- A fully onboarded actor with catalog access must receive the unknown-action errors.
begin;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
set local role authenticated;
do $$
declare request record;
begin
  assert (public.app_query('self')->>'active')::boolean, 'Expected an active fixture';
  perform public.experience_catalog('feed','{"section":"event"}');
  for request in select * from (values
    ('app_query','recommendations','지원하지 않는 조회입니다.'),
    ('app_query','discovery_map','지원하지 않는 조회입니다.'),
    ('app_command','create_group','지원하지 않는 요청입니다.'),
    ('experience_catalog_write','create_group','놀거리 요청을 확인해 주세요.')
  ) as retired(rpc,action,error) loop
    begin
      execute format('select public.%I($1,$2)',request.rpc) using request.action,
        '{"id":"40000000-0000-4000-8000-000000000010","name":"폐기 API 검증",
          "invitees":["10000000-0000-4000-8000-000000000002","10000000-0000-4000-8000-000000000003"]}'::jsonb;
      raise assert_failure using message='Retired RPC accepted '||request.rpc||'/'||request.action;
    exception when raise_exception then
      assert sqlerrm=request.error, sqlerrm;
    end;
  end loop;
end $$;
rollback;
