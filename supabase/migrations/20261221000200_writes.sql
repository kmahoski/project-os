create function project_data.touch_record() returns trigger
language plpgsql security invoker set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    new.revision := old.revision + 1;
    new.updated_at := clock_timestamp();
  end if;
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
    new.last_activity_at := new.updated_at;
  elsif tg_table_name = 'saved_filters' then
    new.name := project_data.clean_text(new.name);
  end if;
  return new;
end
$$;
-- A note edit is meaningful activity but does not invalidate an overview draft.
create trigger normalize_project before insert or update of name,status,archived_at,favorite,revision
on project_data.projects for each row execute function project_data.touch_record();
do $$
declare tbl text;
begin
  foreach tbl in array array['notes','links','repositories','releases','saved_filters'] loop
    execute format('create trigger stamp before insert or update on project_data.%I for each row execute function project_data.touch_record()',tbl);
  end loop;
end
$$;
revoke all on function project_data.touch_record from public,anon,authenticated,service_role;

create function project_data.valid_filters(f jsonb) returns boolean
language sql stable security invoker set search_path = ''
as $$
  select jsonb_typeof(f) = 'object' and not exists (
    select from jsonb_each(f) e where not case
    when e.key = 'query' then jsonb_typeof(e.value) = 'string'
    when e.key in ('favorite','archived','deep') then jsonb_typeof(e.value) = 'boolean'
    when e.key in ('kind','client','status','priority','structure','categories','tags','platforms','ai_tools','models','ides','stack',
      'channel','state','visibility','repository_visibility','publication') and jsonb_typeof(e.value) = 'array'
      then not exists(select from jsonb_array_elements(e.value) t(v) where jsonb_typeof(t.v) <> 'string')
    else false end
  )
$$;
revoke all on function project_data.valid_filters from public,anon,authenticated,service_role;
grant execute on function project_data.valid_filters to authenticated;
alter table project_data.saved_filters add check (project_data.valid_filters(filters));

-- p_expected = 0 creates a row. For an append it is the version the editor saw.
-- The client supplies stable record and request UUIDs across network retries.
create function public.write_record(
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

  if p_project_id is not null then
    update project_data.projects set last_activity_at=clock_timestamp() where id=p_project_id and owner_id=actor;
  end if;
  return p_id;
end
$$;
revoke all on function public.write_record from public,anon,authenticated,service_role;
grant execute on function public.write_record to authenticated;
