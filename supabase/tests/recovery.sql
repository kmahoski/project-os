-- Standalone migration and rollback checks. No file reads or existing data.
begin;
insert into auth.users(id) values
  ('11111111-0000-4000-8000-000000000001'),
  ('11111111-0000-4000-8000-000000000002');
set local role authenticated;
set local request.jwt.claims = '{"sub":"11111111-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';

do $$
declare
  project uuid := gen_random_uuid();
  target uuid := '11111111-0000-4000-8000-000000000002';
  request_id uuid := gen_random_uuid();
  source jsonb;
  preview jsonb;
  imported jsonb;
  altered text;
  body constant text := E'  First line • Здраво\nLast line  \n';
begin
  if has_function_privilege('anon','public.import_workspace(text,text,uuid)','execute') or
     has_function_privilege('anon','public.preview_workspace_import(text,uuid)','execute') then
    raise exception 'Unexpected anonymous recovery access';
  end if;
  perform public.write_record('projects',project,null,0,'{"name":"Winter Atlas","target_date":"2028-02-29"}',gen_random_uuid());
  perform public.write_record('prompt_versions',gen_random_uuid(),project,0,
    jsonb_build_object('body',body),gen_random_uuid());
  source := public.export_workspace();
  perform set_config('request.jwt.claims',jsonb_build_object('sub',target,'is_anonymous',false)::text,true);
  preview := public.preview_workspace_import(source::text,target);
  if preview->>'projects'<>'1' or preview->>'prompt_versions'<>'1' or
     exists(select from project_data.projects) or exists(select from project_data.write_receipts) then
    raise exception 'Preview must be read-only';
  end if;
  foreach altered in array array[
    (source - 'links')::text, (source || '{"folder":"local"}')::text,
    jsonb_set(source,'{projects,0,target_date}','"2027-02-29"')::text,
    jsonb_set(source,'{projects,0,name}','27')::text,
    jsonb_set(source,'{projects,0,stack}','[["nested"]]')::text,
    jsonb_set(source,'{prompt_versions,0,version}','2')::text,
    jsonb_set(source,'{prompt_versions,0,owner_id}',to_jsonb(target))::text,
    jsonb_set(source,'{prompt_versions,0,project_id}',to_jsonb(gen_random_uuid()))::text,
    jsonb_set(source,'{prompt_versions,0,body}',to_jsonb('password=' || repeat('a',24)))::text,
    '{"schema_version":1,' || substr(source::text,2)
  ] loop
    begin
      perform public.preview_workspace_import(altered,target);
      raise exception 'Invalid file accepted';
    exception when sqlstate 'PT422' then null;
    end;
  end loop;
  begin
    perform public.import_workspace(source::text || ' ',preview->>'confirmation',request_id);
    raise exception 'Changed file accepted after preview';
  exception when sqlstate 'PT409' then null;
  end;
  if not public.import_workspace(source::text,preview->>'confirmation',request_id) then
    raise exception 'Recovery failed';
  end if;
  if not public.import_workspace(source::text,preview->>'confirmation',request_id) then
    raise exception 'Recovery retry failed';
  end if;
  if not public.write_confirmed(request_id,request_id) then
    raise exception 'Recovery receipt missing';
  end if;
  imported := public.export_workspace();
  if jsonb_array_length(imported->'projects')<>1 or (imported#>>'{projects,0,id}')::uuid=project or
     (imported#>>'{projects,0,owner_id}')::uuid<>target or
     imported#>>'{projects,0,id}'<>imported#>>'{prompt_versions,0,project_id}' or
     imported#>>'{prompt_versions,0,body}' is distinct from body or
     (source#>'{projects,0}') - 'id' - 'owner_id' is distinct from
       (imported#>'{projects,0}') - 'id' - 'owner_id' then
    raise exception 'A record or reference was changed';
  end if;
  begin
    perform public.import_workspace(source::text,preview->>'confirmation',gen_random_uuid());
    raise exception 'Nonempty destination accepted';
  exception when sqlstate 'PT409' then null;
  end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',target,'is_anonymous',true)::text,true);
  begin
    perform public.preview_workspace_import(source::text,target);
    raise exception 'Anonymous account accepted';
  exception when insufficient_privilege then null;
  end;
end
$$;
rollback;
\echo Workspace recovery checks passed
