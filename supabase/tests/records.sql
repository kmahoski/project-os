-- Runs on an isolated PostgreSQL cluster or a disposable local Supabase stack.
-- Every change is rolled back. No preexisting fixture or password is required.
begin;
insert into auth.users(id) values ('00000000-0000-4000-8000-000000000001'),('00000000-0000-4000-8000-000000000002');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';

do $$
declare
  project uuid := 'aa000000-0000-4000-8000-000000000001';
  book uuid := 'aa000000-0000-4000-8000-000000000002';
  repo uuid := gen_random_uuid();
  req uuid := 'ab000000-0000-4000-8000-000000000001';
  failed_req uuid := gen_random_uuid();
  note uuid := gen_random_uuid();
  release_id uuid := gen_random_uuid();
  payload jsonb := '{"name":"  Prototype  ","project_date":"2024-02-29"}';
  initial_activity timestamptz;
  result jsonb;
  bad jsonb;
begin
  assert not public.write_confirmed(req, project);
  perform public.write_record('projects',project,null,0,payload,req);
  assert public.write_confirmed(req, project);
  assert not public.write_confirmed(req, book);
  perform public.write_record('projects',project,null,0,payload,req);
  assert (select count(*)=1 from public.projects);
  assert (select name='Prototype' and status='Draft' and revision=1 and project_date='2024-02-29' from public.projects where id=project);
  begin
    perform public.write_record('projects',project,null,1,'{"project_date":"infinity"}',gen_random_uuid());
    raise exception 'non-calendar date accepted';
  exception when invalid_parameter_value then null; end;
  for bad in select value from jsonb_array_elements('[
    {}, {"name": {"unexpected": true}}, {"description": 42}, {"favorite":"false"},
    {"archived":null}, {"tags":["Ok",null]}, {"tags":[["A"]]}, {"stack":"C++"},
    {"project_date":"today"}, {"project_date":"01/02/2026"}
  ]') loop
    begin
      perform public.write_record('projects',project,null,1,bad,gen_random_uuid());
      raise exception 'malformed field accepted';
    exception when invalid_parameter_value then null; end;
  end loop;
  begin
    perform public.write_record('projects',project,null,1,
      jsonb_build_object('tags',jsonb_build_array('sample','refresh_token = ' || repeat('x',24))),gen_random_uuid());
    raise exception 'credential in array accepted';
  exception when sqlstate 'PT422' then null; end;
  begin
    perform public.write_record('notes',gen_random_uuid(),project,0,
      jsonb_build_object('body','postgresql://sample:sample@localhost/test'),gen_random_uuid());
    raise exception 'connection credential accepted';
  exception when sqlstate 'PT422' then null; end;
  begin
    perform public.write_record('links',gen_random_uuid(),project,0,
      '{"label":"Bad port","url":"https://example.org:70000/test"}',gen_random_uuid());
    raise exception 'invalid port accepted';
  exception when check_violation then null; end;
  begin
    perform public.write_record('notes',gen_random_uuid(),project,0,
      jsonb_build_object('body','api_key = ' || repeat('x',24)),gen_random_uuid());
    raise exception 'credential accepted';
  exception when sqlstate 'PT422' then null; end;
  begin
    perform public.write_record('prompt_versions',gen_random_uuid(),project,0,
      jsonb_build_object('body','sk-' || repeat('X',24)),gen_random_uuid());
    raise exception 'credential accepted';
  exception when sqlstate 'PT422' then null; end;
  assert public.project_detail(project)->'prompts'='[]';
  assert (select count(*)=1 from project_data.write_receipts);
  begin
    perform public.write_record('projects',project,null,1,'{"name":"reuse"}',req);
    raise exception 'reused request ID';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.write_record('projects',gen_random_uuid(),null,0,'{"name":"  \n\t "}',gen_random_uuid());
    raise exception 'blank name accepted';
  exception when not_null_violation or check_violation then null; end;
  perform public.write_record('projects',project,null,1,
    '{"status":"In Progress","stack":["C++","C#","Next.js","next.JS"," .NET "],"tags":["  AI  ","ai"],"ai_tools":["Claude Code","Codex CLI"],"ides":["Xcode"],"favorite":true}',gen_random_uuid());
  assert (select revision=2 and stack=array['C++','C#','Next.js','.NET'] and tags=array['AI'] from public.projects where id=project);
  begin
    perform public.write_record('projects',project,null,1,'{"name":"overwrite"}',failed_req);
    raise exception 'stale update';
  exception when sqlstate 'PT409' then null; end;
  assert not public.write_confirmed(failed_req, project);
  assert public.write_confirmed(req, project);
  select last_activity_at into initial_activity from public.projects where id=project;
  perform public.project_detail(project);
  perform public.write_record('projects',project,null,2,'{"name":"  Prototype ","tags":["AI","ai"]}',gen_random_uuid());
  assert (select last_activity_at=initial_activity and revision=2 from public.projects where id=project);
  perform public.write_record('notes',note,project,0,'{"body":"## A\n\nA discovery\n"}',gen_random_uuid());
  assert (select last_activity_at>initial_activity and revision=2 from public.projects where id=project);
  select last_activity_at into initial_activity from public.projects where id=project;
  perform public.write_record('notes',note,project,1,'{"body":"## A\n\nA discovery\n"}',gen_random_uuid());
  assert (select last_activity_at=initial_activity from public.projects where id=project);
  assert (select revision=1 from public.notes where id=note);
  assert public.search_projects('{"query":"discovery"}')->>'total'='0';
  assert public.search_projects('{"query":"discovery","deep":true}')->>'total'='1';
  assert public.search_projects('{"query":"C++","stack":["c#","Swift"],"ides":["xcode"]}')->>'total'='1';
  assert public.search_projects('{"query":".NET","ai_tools":["Claude Code"],"stack":["Swift"]}')->>'total'='0';
  perform public.write_record('prompt_versions',gen_random_uuid(),project,0,jsonb_build_object('body',E'  Прва\n```js\nconst a = 1\n```\n'),gen_random_uuid());
  begin
    perform public.write_record('prompt_versions',gen_random_uuid(),project,0,'{"body":"lost"}',gen_random_uuid());
    raise exception 'concurrent append';
  exception when sqlstate 'PT409' then null; end;
  perform public.write_record('prompt_versions',gen_random_uuid(),project,1,'{"body":"Second"}',gen_random_uuid());
  perform public.write_record('prompt_versions',gen_random_uuid(),project,2,
    (select jsonb_build_object('body',body) from public.prompt_versions where version=1),gen_random_uuid());
  assert (select count(distinct body)=1 and count(*)=2 from public.prompt_versions where version in (1,3));
  result := public.project_detail(project);
  assert result#>>'{prompts,0,version}'='3' and not (result#>'{prompts,0}' ? 'body');
  assert public.search_projects('{"query":"прва","deep":true}')->>'total'='1';
  -- Legacy saved searches stay literal. Word mode can span metadata and,
  -- only with permission, multiple separate notes and prompt versions.
  assert public.search_projects('{"query":"C++ Prototype"}')->>'total'='0';
  assert public.search_projects('{"query":"C++   prototype .NET","words":true}')->>'total'='1';
  assert public.search_projects('{"query":"C++ %","words":true}')->>'total'='0';
  assert public.search_projects('{"query":"prototype missing","words":true}')->>'total'='0';
  assert public.search_projects('{"query":"prototype discovery прва","words":true}')->>'total'='0';
  result := public.search_projects('{"query":"prototype discovery прва second","words":true,"deep":true}');
  assert result->>'total'='1' and strpos(result::text,'discovery')=0 and strpos(result::text,'Прва')=0;
  assert not project_data.valid_filters('{"query":"C++","words":"yes"}');
  begin
    update public.prompt_versions set body='changed';
    raise exception 'prompt update';
  exception when insufficient_privilege then null; end;

  perform public.write_record('repositories',gen_random_uuid(),project,0,'{"label":"Full","url":"https://example.com/private","is_primary":true}',gen_random_uuid());
  perform public.write_record('repositories',repo,project,0,'{"label":"Example","url":"https://github.com/example/demo","visibility":"Public","is_primary":true}',gen_random_uuid());
  assert (select count(*)=1 from public.repositories where is_primary);
  assert public.search_projects('{"publication":["Public"]}')->>'total'='0';
  perform public.write_record('releases',release_id,project,0,
    jsonb_build_object('label','Sample','channel','GitHub','repository_id',repo,'state','Live','visibility','Public'),gen_random_uuid());
  perform public.write_record('releases',gen_random_uuid(),project,0,'{"label":"Mac","channel":"App Store","state":"Planned"}',gen_random_uuid());
  assert public.search_projects('{"channel":["GitHub"],"state":["Planned"]}')->>'total'='0';
  assert public.search_projects('{"publication":["Public"],"status":["In Progress"],"repository_visibility":["Private"]}')->>'total'='1';
  assert public.release_queue()#>>'{1,resolved_url}'='https://github.com/example/demo';
  assert public.release_queue()#>>'{1,repository_visibility}'='Public';
  assert public.release_queue()#>>'{0,repository_visibility}' is null;
  begin
    perform public.write_record('repositories',repo,project,1,'{}',gen_random_uuid(),true);
    raise exception 'orphaned release';
  exception when foreign_key_violation then null; end;
  perform public.write_record('links',gen_random_uuid(),project,0,'{"label":"Chat","url":"https://chatgpt.com/c/fiction","original":true}',gen_random_uuid());
  perform public.write_record('links',gen_random_uuid(),project,0,'{"label":"Origin","url":"https://claude.ai/chat/fiction","original":true}',gen_random_uuid());
  assert (select count(*)=1 from public.links where original);
  begin
    perform public.write_record('links',gen_random_uuid(),project,0,'{"label":"Bad","url":"javascript:alert(1)"}',gen_random_uuid());
    raise exception 'unsafe URL';
  exception when check_violation then null; end;
  perform public.write_record('saved_filters',gen_random_uuid(),null,0,'{"name":"My View","filters":{"ides":["Xcode"]}}',gen_random_uuid());
  assert public.workspace_options()#>>'{saved_filters,0,name}'='My View';
  perform public.write_record('projects',book,null,0,'{"name":"Field Guide","kind":"Book","status":"On Hold"}',gen_random_uuid());
  begin
    perform public.write_record('releases',gen_random_uuid(),book,0,jsonb_build_object('channel','GitHub','label','Bad','repository_id',repo),gen_random_uuid());
    raise exception 'cross-project reference';
  exception when foreign_key_violation then null; end;
  perform public.write_record('releases',gen_random_uuid(),book,0,jsonb_build_object('channel','Amazon KDP','label',v),gen_random_uuid())
    from unnest(array['Kindle','Paperback','Hardcover']) v;
  perform public.write_record('projects',book,null,1,'{"archived":true}',gen_random_uuid());
  assert public.search_projects('{"archived":true}')->>'total'='1';
  assert jsonb_array_length(public.export_workspace()->'projects')=2;
  assert jsonb_array_length(public.release_queue())=2;
  perform public.write_record('projects',book,null,2,'{"archived":false}',gen_random_uuid());
  assert (select status='On Hold' from public.projects where id=book);
  declare
    ready_id uuid := gen_random_uuid();
    empty_id uuid := gen_random_uuid();
    ord jsonb;
  begin
    perform public.write_record('projects',ready_id,null,0,'{"name":"Ready to ship"}',gen_random_uuid());
    perform public.write_record('releases',gen_random_uuid(),ready_id,0,
      '{"channel":"Web","label":"Preview","state":"Ready"}',gen_random_uuid());
    perform public.write_record('projects',empty_id,null,0,'{"name":"No releases"}',gen_random_uuid());
    ord := public.search_projects('{}','publication',true)->'items';
    assert ord->0->>'id'=project::text and ord->1->>'id'=ready_id::text;
    assert ord->2->>'id'=book::text and ord->3->>'id'=empty_id::text;
    assert public.search_projects('{}','publication',false)#>>'{items,0,id}'=empty_id::text;
  end;
  assert jsonb_array_length(public.project_detail(book)->'releases')=3;
  perform public.write_record('notes',note,project,1,'{"title":"Updated"}',gen_random_uuid());
  begin
    perform public.write_record('notes',note,project,1,'{}',gen_random_uuid(),true);
    raise exception 'stale delete';
  exception when sqlstate 'PT409' then null; end;
end
$$;

-- Target windows use the requesting device's day, including across
-- February and year boundaries. Keep only the window in saved views.
do $$
declare
  opts jsonb := '{"query":"Deadline","_today":"2028-02-29"}';
  bad jsonb;
  res jsonb;
begin
  assert not project_data.valid_filters('[]') and not project_data.valid_filters('null');
  assert project_data.valid_filters('{"target":["Overdue","Today"]}');
  assert not project_data.valid_filters(opts);
  assert not project_data.valid_filters('{"target":["Tomorrow"]}');
  assert not project_data.valid_filters('{"target":[null]}');
  for bad in select value from jsonb_array_elements('[
    [],null,{"target":"Today"},{"target":["Overdue"]},{"target":["Today"],"_today":"2027-02-29"},
    {"target":["Today"],"_today":"2028-2-29"},{"target":["Today"],"_today":null},
    {"target":["Next 7 days"],"_today":"today"},{"target":["Unrecognized"]}]')
  loop
    begin
      perform public.search_projects(bad);
      raise exception 'invalid target query accepted';
    exception when invalid_parameter_value then null; end;
  end loop;
  perform public.write_record('projects',gen_random_uuid(),null,0,
    jsonb_build_object('name','Deadline '||item,'target_date',day,'status',state),gen_random_uuid())
  from (values ('Old','2027-12-31','On Hold'),('A','2028-02-29','Draft'),('B','2028-02-29','Planned'),
    ('End','2028-03-06','In Progress'),('Outside','2028-03-07','In Progress'),('Unknown',null,'Draft'),
    ('Finished','2028-01-01','Completed'),('Inactive','2027-12-15','Cancelled')) d(item,day,state);
  assert public.search_projects(opts||'{"target":["Overdue"]}')->>'total'='1';
  assert public.search_projects(opts||'{"target":["Today"]}')->>'total'='2';
  assert public.search_projects(opts||'{"target":["Next 7 days"]}')->>'total'='3';
  assert public.search_projects(opts||'{"target":["Overdue","Next 7 days"]}')->>'total'='4';
  assert public.search_projects(opts||'{"target":["No target"]}')->>'total'='1';
  assert public.search_projects(opts||'{"target":["Today"],"_today":"2028-03-01"}')->>'total'='0';
  assert public.search_projects(opts||'{"target":["Today"],"status":["Draft"]}')->>'total'='1';
  res := public.search_projects('{"target":["Open targets"],"query":"Deadline"}','target',false,1,2);
  assert res->>'total'='5' and res#>>'{items,0,name}'='Deadline A' and res#>>'{items,1,name}'='Deadline B';
  res := public.search_projects(opts,'target',true);
  assert res#>>'{items,0,name}'='Deadline Outside' and res#>>'{items,7,name}'='Deadline Unknown';
  assert public.search_projects(opts,'target',false)#>>'{items,7,name}'='Deadline Unknown';
  perform public.write_record('saved_filters',gen_random_uuid(),null,0,
    '{"name":"Target week","filters":{"target":["Next 7 days"]}}',gen_random_uuid());
  begin
    perform public.write_record('saved_filters',gen_random_uuid(),null,0,
      jsonb_build_object('name','Frozen','filters',opts||'{"target":["Today"]}'),gen_random_uuid());
    raise exception 'stored the request clock';
  exception when check_violation then null; end;
end
$$;

set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000002","role":"authenticated"}';
do $$
declare
  tbl text;
  n integer;
  project uuid := 'aa000000-0000-4000-8000-000000000001';
begin
  foreach tbl in array array['projects','notes','links','repositories','releases','prompt_versions','saved_filters'] loop
    execute format('select count(*) from public.%I',tbl) into n;
    assert n=0;
    assert public.export_workspace()->tbl='[]';
    assert not has_table_privilege('authenticated','public.'||tbl,'INSERT,DELETE,UPDATE');
    assert not has_table_privilege('anon','public.'||tbl,'SELECT,INSERT,UPDATE,DELETE');
  end loop;
  assert public.project_detail(project) is null;
  assert not public.write_confirmed('ab000000-0000-4000-8000-000000000001', project);
  assert public.search_projects('{"deep":true}')->>'total'='0';
  assert public.search_projects('{"target":["Open targets"]}')->>'total'='0';
  assert public.release_queue()='[]';
  assert public.workspace_options()->'choices'='{}';
  begin
    perform public.write_record('notes',gen_random_uuid(),project,0,'{"body":"forged"}',gen_random_uuid());
    raise exception 'forged parent accepted';
  exception when sqlstate 'PT404' then null; end;
  begin
    perform public.write_record('projects',project,null,2,'{"favorite":false}',gen_random_uuid());
    raise exception 'cross-owner mutation';
  exception when sqlstate 'PT409' then null; end;
  begin
    perform public.write_record('projects',gen_random_uuid(),null,0,'{"name":"B","owner_id":"00000000-0000-4000-8000-000000000001"}',gen_random_uuid());
    raise exception 'forged owner accepted';
  exception when invalid_parameter_value then null; end;
  begin
    insert into project_data.projects(owner_id,name) values ('00000000-0000-4000-8000-000000000001','Forged');
    raise exception 'RLS check bypassed';
  exception when insufficient_privilege then null; end;
  insert into project_data.projects(name) select 'Page '||i from generate_series(1,1007) i;
  assert jsonb_array_length(public.export_workspace()->'projects')=1007;
  assert jsonb_array_length(public.search_projects('{}','name',false,1000,50)->'items')=7;
  assert public.search_projects('{"query":"Page"}')->>'total'='1007';
  -- Uncompressible titles and channels must not hit the 1/3 page index limit.
  perform public.write_record('projects',gen_random_uuid(),null,0,
    jsonb_build_object('name',(select string_agg(md5(i::text),'') from generate_series(1,150) i)),gen_random_uuid());
  perform public.write_record('releases',gen_random_uuid(),(select id from public.projects where length(name)>4000),0,
    jsonb_build_object('label','Sample','channel',(select string_agg(md5(i::text),'') from generate_series(1,150) i)),gen_random_uuid());
  assert (select count(*)=1 from public.releases where length(channel)>4000);
  begin
    update project_data.projects set owner_id='00000000-0000-4000-8000-000000000001';
    raise exception 'RLS reassignment allowed';
  exception when insufficient_privilege then null; end;
end
$$;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":true}';
do $$
begin
  assert (select count(*)=0 from public.projects);
  assert public.export_workspace()->'projects'='[]';
  assert public.search_projects('{}')->>'total'='0';
  begin
    perform public.write_record('projects',gen_random_uuid(),null,0,'{"name":"Anonymous"}',gen_random_uuid());
    raise exception 'anonymous authenticated identity accepted';
  exception when insufficient_privilege then null; end;
end
$$;
set local role anon;
do $$
begin
  assert not exists(select from pg_proc p where p.pronamespace='public'::regnamespace and
    p.proname in ('write_record','write_confirmed','export_workspace','workspace_options','release_queue','project_detail','search_projects')
    and has_function_privilege('anon',p.oid,'execute'));
end
$$;
rollback;
\echo SQL contract checks passed
