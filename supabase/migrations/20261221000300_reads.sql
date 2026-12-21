-- Values within one dimension are alternatives. Omitted or empty dimensions
-- do not constrain the result. Compare literals, including C++, .NET and C#.
create function project_data.matches(selected jsonb, variadic candidates text[]) returns boolean
language sql immutable parallel safe security invoker set search_path = ''
as $$
  select selected is null or selected = '[]' or exists (
    select from jsonb_array_elements_text(selected) s(v)
    join unnest(candidates) c(v) on lower(s.v)=lower(c.v)
  )
$$;
revoke all on function project_data.matches from public,anon,authenticated,service_role;
grant execute on function project_data.matches to authenticated;

create function public.search_projects(
  p_filters jsonb default '{}', p_sort text default 'activity', p_desc boolean default true,
  p_offset integer default 0, p_limit integer default 40
) returns jsonb stable language plpgsql security invoker set search_path = ''
as $$
declare q text := lower(coalesce(project_data.clean_text(p_filters->>'query'),''));
begin
  if not project_data.valid_filters(p_filters) or p_filters is null
    or p_sort not in ('name','activity','status','kind','date','publication','priority','stack')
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
        case when p_sort='publication' and p_desc then live_count end desc,
        case when p_sort='publication' and not p_desc then live_count end,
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

create function public.project_detail(p_id uuid) returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select jsonb_build_object('project',to_jsonb(p),
    'notes',coalesce((select jsonb_agg(n order by note_date desc,created_at desc,id)
      from project_data.notes n where owner_id=p.owner_id and project_id=p.id),'[]'),
    'prompts',coalesce((select jsonb_agg(v order by version desc) from (
      select id,owner_id,project_id,version,created_at,summary,tool
      from project_data.prompt_versions where owner_id=p.owner_id and project_id=p.id
    ) v),'[]'),
    'links',coalesce((select jsonb_agg(l order by original desc,created_at desc,id)
      from project_data.links l where owner_id=p.owner_id and project_id=p.id),'[]'),
    'repositories',coalesce((select jsonb_agg(r order by is_primary desc,created_at desc,id)
      from project_data.repositories r where owner_id=p.owner_id and project_id=p.id),'[]'),
    'releases',coalesce((select jsonb_agg(r order by planned_date nulls last,created_at,id)
      from project_data.releases r where owner_id=p.owner_id and project_id=p.id),'[]'))
  from project_data.projects p where p.id=p_id
$$;

create function public.release_queue() returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select coalesce(jsonb_agg(to_jsonb(r)||jsonb_build_object(
    'project_name',p.name,'resolved_url',coalesce(r.url,repo.url))
    order by r.state,r.planned_date nulls last,r.id),'[]')
  from project_data.releases r
  join project_data.projects p on p.owner_id=r.owner_id and p.id=r.project_id
  left join project_data.repositories repo on repo.owner_id=r.owner_id and repo.project_id=r.project_id and repo.id=r.repository_id
  where p.archived_at is null
$$;

create function public.workspace_options() returns jsonb
language sql stable security invoker set search_path = ''
as $$
  with options as (
    select k,unnest(labels) v from project_data.projects p cross join lateral (values
      ('kind',array[p.kind]),('client',array[p.client]),('categories',p.categories),('tags',p.tags),
      ('platforms',p.platforms),('ai_tools',p.ai_tools),('ides',p.ides),('models',p.models),('stack',p.stack)
    ) f(k,labels)
    union all select 'channel',channel from project_data.releases
    union all select 'format',format from project_data.releases
  ), unique_values as (
    select k,min(v) v from options where v is not null group by k,lower(v)
  ), choices as (
    select k,jsonb_agg(v order by lower(v)) vals from unique_values group by k
  )
  select jsonb_build_object(
    'choices',coalesce((select jsonb_object_agg(k,vals) from choices),'{}'),
    'saved_filters',coalesce((select jsonb_agg(s order by lower(name),id) from project_data.saved_filters s),'[]'),
    'active',count(*) filter(where archived_at is null),
    'favorites',count(*) filter(where archived_at is null and favorite),
    'archived',count(*) filter(where archived_at is not null)
  ) from project_data.projects
$$;

-- One consistent MVCC snapshot. Each array is aggregated before PostgREST
-- applies its row cap. Only domain data is included, never auth or receipts.
create function public.export_workspace() returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select jsonb_build_object('schema_version',1,'exported_at',now(),
    'projects',coalesce((select jsonb_agg(p order by id) from project_data.projects p),'[]'),
    'notes',coalesce((select jsonb_agg(n order by id) from project_data.notes n),'[]'),
    'prompt_versions',coalesce((select jsonb_agg(p order by project_id,version) from project_data.prompt_versions p),'[]'),
    'links',coalesce((select jsonb_agg(l order by id) from project_data.links l),'[]'),
    'repositories',coalesce((select jsonb_agg(r order by id) from project_data.repositories r),'[]'),
    'releases',coalesce((select jsonb_agg(r order by id) from project_data.releases r),'[]'),
    'saved_filters',coalesce((select jsonb_agg(f order by id) from project_data.saved_filters f),'[]'))
$$;

do $$
declare fn text;
begin
  foreach fn in array array['search_projects','project_detail','release_queue','workspace_options','export_workspace'] loop
    execute format('revoke all on function public.%I from public,anon,authenticated,service_role',fn);
    execute format('grant execute on function public.%I to authenticated',fn);
  end loop;
end
$$;
