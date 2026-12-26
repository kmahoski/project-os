-- Run only inside the temporary cluster created by scripts/sql-unit.sh.
\set ON_ERROR_STOP on
begin;
do $$
begin
  if current_setting('listen_addresses') <> ''
     or current_setting('unix_socket_directories') not like '/tmp/project-os-sql.%' then
    raise exception 'Use the isolated restore test runner';
  end if;
end
$$;
insert into auth.users(id) values
  ('00000000-0000-4000-8000-000000000006'), ('00000000-0000-4000-8000-000000000007');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000006","role":"authenticated"}';
do $$
declare
  p uuid;
  repo uuid;
begin
  p := public.write_record('projects',gen_random_uuid(),null,0,
    '{"name":"Restore Study","status":"In Progress","project_date":"2024-02-29","target_date":"2028-02-29","stack":["C++"]}',gen_random_uuid());
  perform public.write_record('projects',gen_random_uuid(),null,0,
    '{"name":"Private Draft","archived":true}', gen_random_uuid());
  perform public.write_record('links',gen_random_uuid(),p,0,
    '{"label":"Origin","url":"https://example.org/origin","original":true}',gen_random_uuid());
  perform public.write_record('notes',gen_random_uuid(),p,0,
    '{"body":"First line\n\nSecond line"}',gen_random_uuid());
  perform public.write_record('prompt_versions',gen_random_uuid(),p,0,
    '{"body":"  Прва\n\n```\nπ\n```\n"}',gen_random_uuid());
  perform public.write_record('prompt_versions',gen_random_uuid(),p,1,
    '{"body":"Next version.\n"}',gen_random_uuid());
  repo := public.write_record('repositories',gen_random_uuid(),p,0,
    '{"label":"Notebook","visibility":"Public","url":"https://example.org/source"}',gen_random_uuid());
  perform public.write_record('releases',gen_random_uuid(),p,0,
    jsonb_build_object('label','Companion','channel','GitHub','state','Live','visibility','Public','repository_id',repo),gen_random_uuid());
  perform public.write_record('saved_filters','00000000-0000-4000-8000-000000000008',null,0,
    '{"name":"Ready","filters":{"state":["Ready"]}}','00000000-0000-4000-8000-000000000009');
end
$$;
commit;
