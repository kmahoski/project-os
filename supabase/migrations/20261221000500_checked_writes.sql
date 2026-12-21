-- Neither the materialized search nor the queue orders by a free-form
-- B-tree key. Keep indexed values bounded even for long Unicode titles.
drop index project_data.project_name;
drop index project_data.release_channels;
create index project_archive on project_data.projects(owner_id, archived_at desc, id)
  where archived_at is not null;
create index release_visibility on project_data.releases(owner_id, visibility, state, project_id);

create or replace function project_data.touch_record() returns trigger
language plpgsql security invoker set search_path = ''
as $$
begin
  if tg_table_name = 'projects' then
    new.name := project_data.clean_text(new.name);
    new.kind := project_data.clean_text(new.kind);
    new.client := project_data.clean_text(new.client);
    new.description := project_data.clean_text(new.description);
    new.next_action := project_data.clean_text(new.next_action);
    new.categories := project_data.labels(new.categories);
    new.tags := project_data.labels(new.tags);
    new.platforms := project_data.labels(new.platforms);
    new.ai_tools := project_data.labels(new.ai_tools);
    new.models := project_data.labels(new.models);
    new.ides := project_data.labels(new.ides);
    new.stack := project_data.labels(new.stack);
  elsif tg_table_name = 'saved_filters' then
    new.name := project_data.clean_text(new.name);
  end if;

  -- Only meaningful changes move a project up Home or invalidate other
  -- editors. Compare normalized values before assigning server metadata.
  if tg_op = 'UPDATE' then
    if new is not distinct from old then return null; end if;
    new.revision := old.revision + 1;
    new.updated_at := clock_timestamp();
  end if;
  if tg_table_name = 'projects' then
    new.last_activity_at := new.updated_at;
  end if;
  return new;
end
$$;

-- Match the client-side paste guard, including refresh tokens and URLs
-- with a password. Inspect individual strings, including JSON list entries.
-- An untouched field must never prevent another change to an older record.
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
    if entry ~* $key$(\m(sb_secret_|sk-|sk_live_|rk_live_|gh[pousr]_|github_pat_|npm_|xox[baprs]-|AIza)[a-z0-9_-]{16,}|\mAKIA[A-Z0-9]{16}\M|\mbearer\s+[a-z0-9._~+/=-]{16,}|\meyJ[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}|-----BEGIN ([A-Z0-9]+ )?PRIVATE KEY-----|(api[_-]?key|(auth|id|access|refresh)[_-]?token|client[_-]?secret|secret[_-]?access[_-]?key|password|passwd)["']?\s*[:=]\s*["']?[a-z0-9_+./=-]{20,}|\m[a-z][a-z0-9+.-]{0,31}://[^\s/?#@]*:[^\s/?#@]+@)$key$ then
      raise exception using errcode='PT422',message='Remove credentials before saving';
    end if;
  end loop;
  return new;
end
$$;

-- Check the JSON types before jsonb_populate_record can coerce them. In
-- particular, null must never restore an archive, an object must never become
-- a project name, and a relative string must never become a calendar day.
-- Keep the same RPC, owner checks, lock order and idempotency protocol.
create or replace function public.write_record(
  p_kind text, p_id uuid, p_project_id uuid, p_expected integer,
  p_values jsonb, p_request_id uuid, p_delete boolean default false
) returns uuid
language plpgsql volatile security invoker set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  stamp bytea;
  receipt project_data.write_receipts;
  allowed text[];
  current_revision integer;
  v jsonb := p_values;
  pr project_data.projects;
  n project_data.notes;
  l project_data.links;
  r project_data.repositories;
  rel project_data.releases;
  f project_data.saved_filters;
begin
  if actor is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then
    raise exception using errcode='42501',message='Sign in required';
  end if;
  if p_id is null or p_request_id is null or p_expected is null or p_expected < 0
     or p_delete is null or p_kind is null or jsonb_typeof(v) is distinct from 'object' then
    raise exception using errcode='22023',message='Invalid write';
  end if;
  allowed := case p_kind
    when 'projects' then array['name','project_date','description','kind','client','priority','status','favorite',
      'next_action','target_date','categories','tags','structure','platforms','ai_tools','models','ides','stack','archived']
    when 'notes' then array['title','body','note_date']
    when 'prompt_versions' then array['body','summary','tool']
    when 'links' then array['kind','label','url','original']
    when 'repositories' then array['label','url','visibility','default_branch','is_primary']
    when 'releases' then array['label','channel','format','visibility','state','planned_date','actual_date','url','version','repository_id']
    when 'saved_filters' then array['name','filters']
  end;
  if allowed is null or v - allowed <> '{}' or
     ((p_kind in ('projects','saved_filters')) <> (p_project_id is null)) or
     (p_delete and (p_kind in ('projects','prompt_versions') or p_expected = 0 or v <> '{}')) then
    raise exception using errcode='22023',message='Invalid record fields or operation';
  end if;

  stamp := sha256(convert_to(jsonb_build_array(p_kind,p_id,p_project_id,p_expected,v,p_delete)::text,'UTF8'));
  insert into project_data.write_receipts(request_id,fingerprint,record_id)
    values(p_request_id,stamp,p_id) on conflict (owner_id,request_id) do nothing;
  if not found then
    select * into strict receipt from project_data.write_receipts where owner_id = actor and request_id = p_request_id;
    if receipt.fingerprint is distinct from stamp then
      raise exception using errcode='22023',message='A request ID cannot be reused for another change';
    end if;
    return receipt.record_id;
  end if;

  -- Check after the receipt lookup so a retry of an older committed
  -- request still succeeds, even if accepted input types have tightened.
  if not p_delete and (v = '{}' or exists (
    select from jsonb_each(v) e where not case
      when jsonb_typeof(e.value) = 'null' then
        e.key in ('description','client','next_action','target_date','title','summary','tool',
                  'default_branch','format','version','planned_date','actual_date','repository_id')
        or (p_kind='projects' and e.key='kind') or (p_kind='releases' and e.key='url')
      when e.key in ('archived','favorite','original','is_primary') then jsonb_typeof(e.value)='boolean'
      when e.key in ('categories','tags','platforms','ai_tools','models','ides','stack') then
        case when jsonb_typeof(e.value)='array' then
          not exists (select from jsonb_array_elements(e.value) label where jsonb_typeof(label)<>'string')
        else false end
      when e.key='filters' then jsonb_typeof(e.value)='object'
      when e.key in ('project_date','target_date','note_date','planned_date','actual_date') then
        (v->>e.key) ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      else jsonb_typeof(e.value)='string'
    end
  )) then
    raise exception using errcode='22023', message='Invalid record value or empty change';
  end if;

  -- Serialize edits that can change an original, primary or latest version.
  if p_project_id is not null then
    perform 1 from project_data.projects where owner_id = actor and id = p_project_id for update;
    if not found then raise exception using errcode='PT404',message='Project unavailable'; end if;
  end if;
  if p_kind = 'prompt_versions' then
    select coalesce(max(version),0) into current_revision from project_data.prompt_versions
      where owner_id = actor and project_id = p_project_id;
  elsif p_expected > 0 then
    -- Table names can only come from the allowlist above.
    execute format('select revision from project_data.%I where owner_id = $1 and id = $2 %s for update',
      p_kind,case when p_project_id is not null then 'and project_id = $3' else '' end)
      into current_revision using actor,p_id,p_project_id;
  else
    current_revision := 0;
  end if;
  if current_revision is distinct from p_expected then
    raise exception using errcode='PT409',message='Record changed or removed. Reload or merge your draft.';
  end if;

  if p_delete then
    execute format('delete from project_data.%I where owner_id = $1 and id = $2 and revision = $3',p_kind)
      using actor,p_id,p_expected;
  elsif p_kind = 'projects' then
    if p_expected = 0 then
      insert into project_data.projects(id,name,project_date,description,kind,client,priority,status,favorite,next_action,
        target_date,categories,tags,structure,platforms,ai_tools,models,ides,stack,archived_at)
      select p_id,x.name,coalesce(x.project_date,current_date),x.description,x.kind,x.client,coalesce(x.priority,'Normal'),
        coalesce(x.status,'Draft'),coalesce(x.favorite,false),x.next_action,x.target_date,x.categories,x.tags,
        coalesce(x.structure,'None'),x.platforms,x.ai_tools,x.models,x.ides,x.stack,
        case when (v->>'archived')::boolean then now() end
        from jsonb_populate_record(null::project_data.projects,v) x;
    else
      select * into pr from project_data.projects where id = p_id and owner_id = actor;
      pr := jsonb_populate_record(pr,v);
      update project_data.projects set name=pr.name,project_date=pr.project_date,description=pr.description,
        kind=pr.kind,client=pr.client,priority=pr.priority,status=pr.status,favorite=pr.favorite,
        next_action=pr.next_action,target_date=pr.target_date,categories=pr.categories,tags=pr.tags,
        structure=pr.structure,platforms=pr.platforms,ai_tools=pr.ai_tools,models=pr.models,ides=pr.ides,stack=pr.stack,
        archived_at=case when not v ? 'archived' then archived_at when (v->>'archived')::boolean then coalesce(archived_at,now()) end
      where id=p_id and owner_id=actor and revision=p_expected;
    end if;
  elsif p_kind = 'prompt_versions' then
    insert into project_data.prompt_versions(id,project_id,version,body,summary,tool)
      values(p_id,p_project_id,p_expected+1,v->>'body',project_data.clean_text(v->>'summary'),project_data.clean_text(v->>'tool'));
  elsif p_kind = 'notes' then
    if p_expected > 0 then select * into n from project_data.notes where id=p_id and owner_id=actor; end if;
    n := jsonb_populate_record(n,v);
    n.title := project_data.clean_text(n.title);
    if p_expected = 0 then
      insert into project_data.notes(id,project_id,title,body,note_date)
        values(p_id,p_project_id,n.title,n.body,coalesce(n.note_date,current_date));
    else
      update project_data.notes set title=n.title,body=n.body,note_date=n.note_date where id=p_id and owner_id=actor and revision=p_expected;
    end if;
  elsif p_kind = 'links' then
    if p_expected > 0 then select * into l from project_data.links where id=p_id and owner_id=actor; end if;
    l := jsonb_populate_record(l,v);
    l.label := project_data.clean_text(l.label);
    l.url := project_data.clean_text(l.url);
    if l.original then
      update project_data.links set original=false where owner_id=actor and project_id=p_project_id and original and id<>p_id;
    end if;
    if p_expected = 0 then
      insert into project_data.links(id,project_id,kind,label,url,original)
        values(p_id,p_project_id,coalesce(l.kind,'Conversation'),l.label,l.url,coalesce(l.original,false));
    else
      update project_data.links set kind=l.kind,label=l.label,url=l.url,original=l.original where id=p_id and owner_id=actor and revision=p_expected;
    end if;
  elsif p_kind = 'repositories' then
    if p_expected > 0 then select * into r from project_data.repositories where id=p_id and owner_id=actor; end if;
    r := jsonb_populate_record(r,v);
    r.label := project_data.clean_text(r.label);
    r.url := project_data.clean_text(r.url);
    r.default_branch := project_data.clean_text(r.default_branch);
    if r.is_primary then
      update project_data.repositories set is_primary=false where owner_id=actor and project_id=p_project_id and is_primary and id<>p_id;
    end if;
    if p_expected = 0 then
      insert into project_data.repositories(id,project_id,label,url,visibility,default_branch,is_primary)
        values(p_id,p_project_id,r.label,r.url,coalesce(r.visibility,'Private'),r.default_branch,coalesce(r.is_primary,false));
    else
      update project_data.repositories set label=r.label,url=r.url,visibility=r.visibility,default_branch=r.default_branch,is_primary=r.is_primary
        where id=p_id and owner_id=actor and revision=p_expected;
    end if;
  elsif p_kind = 'releases' then
    if p_expected > 0 then select * into rel from project_data.releases where id=p_id and owner_id=actor; end if;
    rel := jsonb_populate_record(rel,v);
    rel.label := project_data.clean_text(rel.label);
    rel.channel := project_data.clean_text(rel.channel);
    rel.url := project_data.clean_text(rel.url);
    rel.format := project_data.clean_text(rel.format);
    rel.version := project_data.clean_text(rel.version);
    if p_expected = 0 then
      insert into project_data.releases(id,project_id,label,channel,format,visibility,state,planned_date,actual_date,url,version,repository_id)
        values(p_id,p_project_id,rel.label,rel.channel,rel.format,coalesce(rel.visibility,'Private'),coalesce(rel.state,'Planned'),
          rel.planned_date,rel.actual_date,rel.url,rel.version,rel.repository_id);
    else
      update project_data.releases set label=rel.label,channel=rel.channel,format=rel.format,visibility=rel.visibility,
        state=rel.state,planned_date=rel.planned_date,actual_date=rel.actual_date,url=rel.url,version=rel.version,repository_id=rel.repository_id
        where id=p_id and owner_id=actor and revision=p_expected;
    end if;
  elsif p_kind = 'saved_filters' then
    if p_expected > 0 then select * into f from project_data.saved_filters where id=p_id and owner_id=actor; end if;
    f := jsonb_populate_record(f,v);
    if p_expected = 0 then
      insert into project_data.saved_filters(id,name,filters) values(p_id,f.name,f.filters);
    else
      update project_data.saved_filters set name=f.name,filters=f.filters where id=p_id and owner_id=actor and revision=p_expected;
    end if;
  end if;

  -- The trigger suppresses unchanged updates. EXECUTE for a delete does
  -- not set FOUND, but the row's revision was locked and checked above.
  if p_project_id is not null and (p_delete or found) then
    update project_data.projects set last_activity_at=clock_timestamp() where id=p_project_id and owner_id=actor;
  end if;
  return p_id;
end
$$;
revoke all on function public.write_record from public,anon,authenticated,service_role;
grant execute on function public.write_record to authenticated;

-- Sort publication by the displayed counts, then the stable project ID.
-- Zero live releases can mean ready, planned, retired or no releases yet.
create or replace function public.search_projects(
  p_filters jsonb default '{}', p_sort text default 'activity', p_desc boolean default true,
  p_offset integer default 0, p_limit integer default 40
) returns jsonb stable language plpgsql security invoker set search_path = ''
as $$
declare q text := lower(coalesce(project_data.clean_text(p_filters->>'query'),''));
begin
  if not project_data.valid_filters(p_filters) or p_filters is null
    or p_sort is null or p_desc is null or p_sort not in ('name','activity','status','kind','date','publication','priority','stack')
    or p_offset < 0 or p_limit not between 1 and 200 or p_offset is null or p_limit is null then
    raise exception using errcode='22023',message='Invalid search options';
  end if;
  return (
    with matched as materialized (
      select p.*, counts.*
      from project_data.projects p
      cross join lateral (
        select count(*) release_count,
          count(*) filter (where state='Live') live_count,
          count(*) filter (where state='Live' and visibility='Public') public_count,
          count(*) filter (where state='Ready') ready_count,
          count(*) filter (where state='Planned') planned_count
        from project_data.releases where owner_id=p.owner_id and project_id=p.id
      ) counts
      where (p.archived_at is not null) = coalesce((p_filters->>'archived')::boolean,false)
        and (not coalesce((p_filters->>'favorite')::boolean,false) or p.favorite)
        and (q='' or strpos(lower(concat_ws(chr(10),p.name,p.description,p.kind,p.client,p.next_action,
          array_to_string(p.categories||p.tags||p.ai_tools||p.models||p.ides||p.stack||p.platforms,chr(10)))),q)>0
          or (coalesce((p_filters->>'deep')::boolean,false) and (
            exists(select from project_data.notes n where n.owner_id=p.owner_id and n.project_id=p.id and
              strpos(lower(concat_ws(chr(10),n.title,n.body)),q)>0)
            or exists(select from project_data.prompt_versions v where v.owner_id=p.owner_id and v.project_id=p.id and
              strpos(lower(concat_ws(chr(10),v.body,v.summary)),q)>0))))
        and project_data.matches(p_filters->'status',p.status::text)
        and project_data.matches(p_filters->'priority',p.priority::text)
        and project_data.matches(p_filters->'kind',p.kind)
        and project_data.matches(p_filters->'client',p.client)
        and project_data.matches(p_filters->'structure',p.structure::text)
        and project_data.matches(p_filters->'categories',variadic p.categories)
        and project_data.matches(p_filters->'tags',variadic p.tags)
        and project_data.matches(p_filters->'platforms',variadic p.platforms)
        and project_data.matches(p_filters->'ai_tools',variadic p.ai_tools)
        and project_data.matches(p_filters->'models',variadic p.models)
        and project_data.matches(p_filters->'ides',variadic p.ides)
        and project_data.matches(p_filters->'stack',variadic p.stack)
        and project_data.matches(p_filters->'publication',
          case when counts.live_count>0 then 'Live' else 'No Live Releases' end,
          case when counts.public_count>0 then 'Public' end,
          case when counts.release_count=0 then 'No Releases' end)
        and (coalesce(p_filters->'repository_visibility','[]')='[]' or exists(
          select from project_data.repositories r where r.owner_id=p.owner_id and r.project_id=p.id
            and project_data.matches(p_filters->'repository_visibility',r.visibility::text)))
        -- Match all publication dimensions on the same deliverable.
        and ((coalesce(p_filters->'channel','[]')='[]' and coalesce(p_filters->'state','[]')='[]'
            and coalesce(p_filters->'visibility','[]')='[]') or exists(
          select from project_data.releases r where r.owner_id=p.owner_id and r.project_id=p.id
            and project_data.matches(p_filters->'channel',r.channel)
            and project_data.matches(p_filters->'state',r.state::text)
            and project_data.matches(p_filters->'visibility',r.visibility::text)))
    ), ordered as (
      select m.*, row_number() over(order by
        case when p_sort='activity' and p_desc then last_activity_at end desc,
        case when p_sort='activity' and not p_desc then last_activity_at end,
        case when p_sort='date' and p_desc then project_date end desc,
        case when p_sort='date' and not p_desc then project_date end,
        case when p_sort='publication' and p_desc then
          array[live_count,public_count,ready_count,planned_count,release_count] end desc,
        case when p_sort='publication' and not p_desc then
          array[live_count,public_count,ready_count,planned_count,release_count] end,
        case when p_sort='priority' and p_desc then priority end desc,
        case when p_sort='priority' and not p_desc then priority end,
        case when p_desc then case p_sort when 'name' then lower(name) when 'kind' then lower(kind)
          when 'status' then status::text when 'stack' then lower(array_to_string(stack,',')) end end desc nulls last,
        case when not p_desc then case p_sort when 'name' then lower(name) when 'kind' then lower(kind)
          when 'status' then status::text when 'stack' then lower(array_to_string(stack,',')) end end nulls last,
        id) as position
      from matched m
    )
    select jsonb_build_object('total',(select count(*) from matched),
      'items',coalesce(jsonb_agg(to_jsonb(o)-'position' order by position),'[]'))
    from ordered o where position>p_offset and position<=p_offset::bigint+p_limit
  );
end
$$;
