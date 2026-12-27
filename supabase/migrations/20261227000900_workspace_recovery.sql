-- Accept the exact, portable version 1 envelope produced by export_workspace.
-- Passing the original text lets us reject duplicate JSON keys before any
-- parser can discard them. Neither a preview nor a receipt stores this text.

-- Use the same paste guard for an entire file and for individual writes.
create function project_data.has_credentials(value text) returns boolean
language sql immutable strict security invoker set search_path = ''
as $$ select value ~* $key$(\m(sb_secret_|sk-|sk_live_|rk_live_|gh[pousr]_|github_pat_|npm_|xox[baprs]-|AIza)[a-z0-9_-]{16,}|\mAKIA[A-Z0-9]{16}\M|\mbearer\s+[a-z0-9._~+/=-]{16,}|\meyJ[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}|-----BEGIN ([A-Z0-9]+ )?PRIVATE KEY-----|(api[_-]?key|(auth|id|access|refresh)[_-]?token|client[_-]?secret|secret[_-]?access[_-]?key|password|passwd)["']?\s*[:=]\s*["']?[a-z0-9_+./=-]{20,}|\m[a-z][a-z0-9+.-]{0,31}://[^\s/?#@]*:[^\s/?#@]+@)$key$ $$;

create or replace function project_data.protect_private_text() returns trigger
language plpgsql security invoker set search_path = ''
as $$
declare
  prior jsonb := case when tg_op='UPDATE' then to_jsonb(old) end;
  entry text;
begin
  for entry in
    select s.val #>> '{}' from jsonb_each(to_jsonb(new)) e
      cross join lateral jsonb_path_query(e.value, 'strict $.** ? (@.type() == "string")') s(val)
    where prior is null or e.value is distinct from prior->e.key
  loop
    if project_data.has_credentials(entry) then
      raise exception using errcode='PT422',message='Remove credentials before saving';
    end if;
  end loop;
  return new;
end
$$;

-- This validator never writes, even to a temporary table. Use only the fixed
-- relations below. Type round-tripping rejects unknown / missing fields and
-- silent coercions such as a string in a numeric or Boolean field. PostgreSQL
-- renders timestamps in the session's zone, so compare their syntax separately.
create function project_data.checked_workspace(p_document text) returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  kinds constant text[] := array['projects','notes','prompt_versions','links','repositories','releases','saved_filters'];
  instant constant text := '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?(Z|[+-][0-9]{2}:[0-9]{2})$';
  doc jsonb;
  kind text;
  relation regclass;
  mandatory text[];
  times text[];
  dates text[];
  checks text;
  valid boolean;
begin
  if p_document is null or octet_length(p_document) > 8388608 or
     not (p_document is json object with unique keys) then
    raise exception using errcode='PT422', message='Choose an unmodified JSON export up to 8 MiB.';
  end if;
  doc := p_document::jsonb;
  if doc->'schema_version' is distinct from '1'::jsonb or
     not (doc ?& kinds) or doc - kinds - 'schema_version' - 'exported_at' <> '{}'::jsonb or
     not coalesce(doc->>'exported_at' ~ instant and pg_input_is_valid(doc->>'exported_at','timestamptz'), false) then
    raise exception using errcode='PT422', message='Choose a complete version 1 workspace export.';
  end if;
  foreach kind in array kinds loop
    if jsonb_typeof(doc->kind) is distinct from 'array' then
      raise exception using errcode='PT422', message='The export is missing a list of records.';
    end if;

    -- Reuse this schema's required columns, date types and CHECK constraints,
    -- including the URL and saved-filter rules. The caller cannot create or
    -- modify objects in project_data. File data is bound as values only.
    relation := format('project_data.%I',kind)::regclass;
    select array_agg(attname::text) filter (where attnotnull),
           coalesce(array_agg(attname::text) filter (where atttypid='timestamptz'::regtype),'{}'),
           coalesce(array_agg(attname::text) filter (where atttypid='date'::regtype),'{}')
      into mandatory, times, dates
      from pg_attribute where attrelid=relation and attnum>0 and not attisdropped;
    select string_agg('(' || pg_get_expr(conbin,conrelid) || ') is not false',' and ')
      into checks from pg_constraint where conrelid=relation and contype='c';
    execute format($validate$
      select count(*)=count(distinct r.id) and coalesce(bool_and(
        (e.item - $2) = (to_jsonb(r) - $2)
        and e.item ?& $2
        and not exists (select from unnest($3) a(k) where e.item->>a.k is null)
        and not exists (select from unnest($2) a(k) where e.item->>a.k !~ $4)
        and not exists (select from unnest($5) a(k) where e.item->>a.k !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
        and (%s)
      ),true)
      from jsonb_array_elements($1) e(item)
      cross join lateral jsonb_populate_record(null::project_data.%I,e.item) r
    $validate$,coalesce(checks,'true'),kind) into valid using doc->kind,times,mandatory,instant,dates;
    if not valid then
      raise exception using errcode='PT422', message='Invalid record or duplicate ID in ' || kind || '.';
    end if;
  end loop;

  if (select count(distinct item->>'owner_id') from unnest(kinds) t(k)
      cross join lateral jsonb_array_elements(doc->t.k) e(item)) <> 1 then
    raise exception using errcode='PT422', message='Choose a nonempty export from one account.';
  end if;

  -- Reject records the normal insert triggers would silently change.
  if exists (
    select from jsonb_populate_recordset(null::project_data.projects,doc->'projects') p
    where p.description is distinct from project_data.clean_text(p.description)
       or p.client is distinct from project_data.clean_text(p.client)
       or p.kind is distinct from project_data.clean_text(p.kind)
       or p.next_action is distinct from project_data.clean_text(p.next_action)
       or p.categories <> project_data.labels(p.categories) or p.tags <> project_data.labels(p.tags)
       or p.platforms <> project_data.labels(p.platforms) or p.ai_tools <> project_data.labels(p.ai_tools)
       or p.models <> project_data.labels(p.models) or p.ides <> project_data.labels(p.ides)
       or p.stack <> project_data.labels(p.stack)
  ) or exists (
    select from jsonb_array_elements(doc->'saved_filters') f(item)
    where item->>'name' is distinct from project_data.clean_text(item->>'name')
  ) or exists (
    select from jsonb_array_elements(doc->'saved_filters') f(item)
    group by lower(item->>'name') having count(*)>1
  ) then
    raise exception using errcode='PT422', message='Check project fields and saved view names.';
  end if;

  if exists (
    select from unnest(array['notes','prompt_versions','links','repositories','releases']) t(k)
    cross join lateral jsonb_array_elements(doc->t.k) e(item)
    where e.item->>'project_id' not in (select row_data->>'id'
                                      from jsonb_array_elements(doc->'projects') p(row_data))
  ) or exists (
    select from jsonb_array_elements(doc->'releases') e(item)
    where e.item->>'repository_id' is not null and
      (e.item->>'repository_id',e.item->>'project_id') not in (
        select row_data->>'id',row_data->>'project_id' from jsonb_array_elements(doc->'repositories') r(row_data))
  ) then
    raise exception using errcode='PT422', message='A project or repository reference is missing or inconsistent.';
  end if;

  if exists (
    select from jsonb_array_elements(doc->'prompt_versions') e(item)
    group by item->>'project_id'
    having max((item->>'version')::integer)<>count(*) or count(distinct item->>'version')<>count(*)
  ) or exists (
    select from jsonb_array_elements(doc->'links') e(item)
    where item->'original'='true'::jsonb group by item->>'project_id' having count(*)>1
  ) or exists (
    select from jsonb_array_elements(doc->'repositories') e(item)
    where item->'is_primary'='true'::jsonb group by item->>'project_id' having count(*)>1
  ) then
    raise exception using errcode='PT422', message='Check prompt numbering, original conversations and primary repositories.';
  end if;
  if exists (select from jsonb_path_query(doc,'strict $.** ? (@.type() == "string")') s(v)
             where project_data.has_credentials(s.v #>> '{}')) then
    raise exception using errcode='PT422', message='The file may contain credentials. Review it privately.';
  end if;
  return doc;
exception when data_exception or program_limit_exceeded then
  -- Cast errors can include the offending data. Keep it out of the response.
  raise exception using errcode='PT422', message='Invalid value in ' || coalesce(kind,'the export') || '.';
end
$$;

-- Normal writes claim a receipt before touching any record. Let them run
-- concurrently, but serialize an import with all writes for that account.
create function project_data.lock_workspace_write() returns trigger
language plpgsql security invoker set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock_shared(hashtextextended(auth.uid()::text, 9));
  return new;
end
$$;
revoke all on function project_data.lock_workspace_write from public,anon,authenticated,service_role;
create trigger workspace_write_lock before insert on project_data.write_receipts
  for each row execute function project_data.lock_workspace_write();

-- Only projects and saved filters can exist without a parent. This includes
-- archived projects, which are easy to overlook in an otherwise empty list.
create function project_data.require_empty_workspace() returns void
language plpgsql stable security invoker set search_path = ''
as $$
begin
  if exists(select from project_data.projects) or exists(select from project_data.saved_filters) then
    raise exception using errcode='PT409', message='Recovery requires a workspace with no projects or saved views.';
  end if;
end
$$;

-- Bind the confirmation to both the exact bytes reviewed and the destination.
create function project_data.workspace_fingerprint(p_document text) returns bytea
language plpgsql stable security invoker set search_path = ''
as $$
begin
  if auth.uid() is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then
    raise exception using errcode='42501', message='Sign in required';
  end if;
  if p_document is null or octet_length(p_document)>8388608 then
    raise exception using errcode='PT422', message='Choose an export up to 8 MiB.';
  end if;
  return sha256(convert_to('workspace-v1/' || auth.uid()::text || '/' || p_document, 'UTF8'));
end
$$;

create function public.preview_workspace_import(p_document text, p_owner uuid) returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  stamp bytea := project_data.workspace_fingerprint(p_document);
  doc jsonb;
begin
  if p_owner is distinct from auth.uid() then
    raise exception using errcode='42501', message='The signed-in account changed.';
  end if;
  perform project_data.require_empty_workspace();
  doc := project_data.checked_workspace(p_document);
  return jsonb_build_object(
    'confirmation',encode(stamp,'hex'),
    'exported_at',doc->'exported_at',
    'projects',jsonb_array_length(doc->'projects'),
    'archived',(select count(*) from jsonb_array_elements(doc->'projects') p(item)
                where item->>'archived_at' is not null),
    'notes',jsonb_array_length(doc->'notes'),
    'prompt_versions',jsonb_array_length(doc->'prompt_versions'),
    'links',jsonb_array_length(doc->'links'),
    'repositories',jsonb_array_length(doc->'repositories'),
    'releases',jsonb_array_length(doc->'releases'),
    'saved_filters',jsonb_array_length(doc->'saved_filters')
  );
end
$$;

create function public.import_workspace(p_document text, p_confirmation text, p_request_id uuid)
returns boolean language plpgsql volatile security invoker set search_path = ''
as $$
declare
  stamp bytea := project_data.workspace_fingerprint(p_document);
  actor uuid := auth.uid();
  receipt project_data.write_receipts;
  doc jsonb;
  projects_map jsonb;
  repositories_map jsonb;
begin
  if p_confirmation is distinct from encode(stamp,'hex') or p_request_id is null then
    raise exception using errcode='PT409', message='Review the export again for this account.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(actor::text, 9));
  select * into receipt from project_data.write_receipts
    where owner_id=actor and request_id=p_request_id;
  if found then
    if receipt.fingerprint<>stamp or receipt.record_id<>p_request_id then
      raise exception using errcode='PT409', message='This request has already been used.';
    end if;
    return true;
  end if;
  perform project_data.require_empty_workspace();
  doc := project_data.checked_workspace(p_document);

  -- Fresh IDs avoid collisions with the original workspace, prior write
  -- receipts and local folder bookmarks. Every reference is mapped below.
  select jsonb_object_agg(item->>'id', gen_random_uuid()) into projects_map
    from jsonb_array_elements(doc->'projects') e(item);
  select jsonb_object_agg(item->>'id', gen_random_uuid()) into repositories_map
    from jsonb_array_elements(doc->'repositories') e(item);

  insert into project_data.projects(
    id,owner_id,name,project_date,description,kind,client,priority,status,favorite,next_action,
    target_date,categories,tags,structure,platforms,ai_tools,models,ides,stack,archived_at,
    revision,created_at,updated_at,last_activity_at)
  select (projects_map->>p.id::text)::uuid,actor,p.name,p.project_date,p.description,p.kind,p.client,
    p.priority,p.status,p.favorite,p.next_action,p.target_date,p.categories,p.tags,p.structure,p.platforms,
    p.ai_tools,p.models,p.ides,p.stack,p.archived_at,p.revision,p.created_at,p.updated_at,p.last_activity_at
    from jsonb_populate_recordset(null::project_data.projects,doc->'projects') p;

  -- The normal insert trigger initializes last activity to the project edit.
  -- Later child changes may have advanced it without revising that project.
  update project_data.projects p set last_activity_at=src.last_activity_at
    from jsonb_populate_recordset(null::project_data.projects,doc->'projects') src
    where p.owner_id=actor and p.id=(projects_map->>src.id::text)::uuid
      and p.last_activity_at<>src.last_activity_at;

  insert into project_data.notes(owner_id,project_id,title,body,note_date,revision,created_at,updated_at)
    select actor,(projects_map->>n.project_id::text)::uuid,n.title,n.body,n.note_date,n.revision,n.created_at,n.updated_at
    from jsonb_populate_recordset(null::project_data.notes,doc->'notes') n;

  insert into project_data.prompt_versions(owner_id,project_id,version,body,summary,tool,created_at)
    select actor,(projects_map->>v.project_id::text)::uuid,v.version,v.body,v.summary,v.tool,v.created_at
    from jsonb_populate_recordset(null::project_data.prompt_versions,doc->'prompt_versions') v;

  insert into project_data.links(owner_id,project_id,kind,label,url,original,revision,created_at,updated_at)
    select actor,(projects_map->>l.project_id::text)::uuid,l.kind,l.label,l.url,l.original,l.revision,l.created_at,l.updated_at
    from jsonb_populate_recordset(null::project_data.links,doc->'links') l;

  insert into project_data.repositories(
    id,owner_id,project_id,label,url,visibility,default_branch,is_primary,revision,created_at,updated_at)
    select (repositories_map->>r.id::text)::uuid,actor,(projects_map->>r.project_id::text)::uuid,
      r.label,r.url,r.visibility,r.default_branch,r.is_primary,r.revision,r.created_at,r.updated_at
    from jsonb_populate_recordset(null::project_data.repositories,doc->'repositories') r;

  insert into project_data.releases(
    owner_id,project_id,label,channel,format,visibility,state,planned_date,actual_date,url,version,
    repository_id,revision,created_at,updated_at)
    select actor,(projects_map->>r.project_id::text)::uuid,r.label,r.channel,r.format,r.visibility,r.state,
      r.planned_date,r.actual_date,r.url,r.version,(repositories_map->>r.repository_id::text)::uuid,
      r.revision,r.created_at,r.updated_at
    from jsonb_populate_recordset(null::project_data.releases,doc->'releases') r;

  insert into project_data.saved_filters(owner_id,name,filters,revision,created_at,updated_at)
    select actor,s.name,s.filters,s.revision,s.created_at,s.updated_at
    from jsonb_populate_recordset(null::project_data.saved_filters,doc->'saved_filters') s;
  insert into project_data.write_receipts(owner_id,request_id,record_id,fingerprint)
    values(actor,p_request_id,p_request_id,stamp);
  return true;
exception when data_exception or integrity_constraint_violation or program_limit_exceeded then
  raise exception using errcode='PT422', message='Recovery failed. No records were imported.';
end
$$;

revoke all on function project_data.has_credentials, project_data.require_empty_workspace,
  project_data.checked_workspace, project_data.workspace_fingerprint,
  public.preview_workspace_import, public.import_workspace from public, anon, authenticated, service_role;
grant execute on function project_data.has_credentials, project_data.require_empty_workspace,
  project_data.checked_workspace, project_data.workspace_fingerprint,
  public.preview_workspace_import, public.import_workspace to authenticated;
