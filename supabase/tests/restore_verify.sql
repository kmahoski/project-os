-- One deterministic snapshot on stdout, compared inside the private test directory.
begin;
do $$
begin
  if current_setting('listen_addresses') <> ''
     or current_setting('unix_socket_directories') not like '/tmp/project-os-sql.%' then
    raise exception 'Use the isolated restore test runner';
  end if;
end
$$;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000006","role":"authenticated"}';
do $$
declare
  result jsonb := public.export_workspace();
begin
  assert jsonb_array_length(result->'projects') = 2;
  assert jsonb_array_length(result->'prompt_versions') = 2;
  assert result->'prompt_versions'->0->>'body' = E'  Прва\n\n```\nπ\n```\n';
  assert public.release_queue()->0->>'resolved_url' = 'https://example.org/source';
  assert public.release_queue()->0->>'repository_visibility' =
    (select visibility::text from public.repositories where url = 'https://example.org/source');
  assert public.search_projects('{"archived":true}')->>'total' = '1';
  assert public.search_projects('{"query":"C++"}')->>'total' = '1';
  assert public.search_projects('{"target":["Today"],"_today":"2028-02-29"}','target',false)->>'total'='1';
  assert public.write_record('saved_filters','00000000-0000-4000-8000-000000000008',null,0,
    '{"name":"Ready","filters":{"state":["Ready"]}}','00000000-0000-4000-8000-000000000009')
    = '00000000-0000-4000-8000-000000000008'::uuid;
  assert (select count(*) = 9 from project_data.write_receipts);
  assert not has_function_privilege('anon','public.export_workspace()','execute');
  assert not has_table_privilege('authenticated','public.projects','update');
end
$$;
select public.export_workspace() - 'exported_at';
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000007","role":"authenticated"}';
do $$
begin
  assert not exists(select from public.projects);
  assert not exists(select from public.prompt_versions);
  assert not exists(select from project_data.write_receipts);
  assert public.export_workspace()->'projects' = '[]';
  assert public.release_queue() = '[]';
end
$$;
rollback;
