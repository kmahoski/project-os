-- Preserve existing signatures, grants and owner policies. Neither search
-- results nor the queue return note text or prompt bodies.
create or replace function project_data.valid_filters(f jsonb) returns boolean
language sql stable security invoker set search_path = ''
as $$
  select jsonb_typeof(f) = 'object' and not exists (
    select from jsonb_each(f) e where not case
    when e.key = 'query' then jsonb_typeof(e.value) = 'string'
    when e.key in ('favorite','archived','deep','words') then jsonb_typeof(e.value) = 'boolean'
    when e.key in ('kind','client','status','priority','structure','categories','tags','platforms','ai_tools','models','ides','stack',
      'channel','state','visibility','repository_visibility','publication') and jsonb_typeof(e.value) = 'array'
      then not exists(select from jsonb_array_elements(e.value) t(v) where jsonb_typeof(t.v) <> 'string')
    else false end
  )
$$;

create or replace function public.search_projects(
  p_filters jsonb default '{}', p_sort text default 'activity', p_desc boolean default true,
  p_offset integer default 0, p_limit integer default 40
) returns jsonb stable language plpgsql security invoker set search_path = ''
as $$
declare
  q text := lower(normalize(coalesce(project_data.clean_text(p_filters->>'query'),'')));
  terms text[];
begin
  if not project_data.valid_filters(p_filters) or p_filters is null
    or p_sort is null or p_desc is null or p_sort not in ('name','activity','status','kind','date','publication','priority','stack')
    or p_offset < 0 or p_limit not between 1 and 200 or p_offset is null or p_limit is null then
    raise exception using errcode='22023',message='Invalid search options';
  end if;
  -- Old clients and saved views keep literal substring matching. New searches
  -- can require every word across fields without interpreting SQL wildcards.
  terms := case when coalesce((p_filters->>'words')::boolean,false)
    then regexp_split_to_array(q,'[[:space:]]+') else array[q] end;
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
        and (q='' or not exists (
          select from unnest(terms) as t(word)
          where strpos(lower(normalize(concat_ws(chr(10),p.name,p.description,p.kind,p.client,p.next_action,
            array_to_string(p.categories||p.tags||p.ai_tools||p.models||p.ides||p.stack||p.platforms,chr(10))))),t.word)=0
            and not (coalesce((p_filters->>'deep')::boolean,false) and (
              exists(select from project_data.notes n where n.owner_id=p.owner_id and n.project_id=p.id and
                strpos(lower(normalize(concat_ws(chr(10),n.title,n.body))),t.word)>0)
              or exists(select from project_data.prompt_versions v where v.owner_id=p.owner_id and v.project_id=p.id and
                strpos(lower(normalize(concat_ws(chr(10),v.body,v.summary))),t.word)>0)))))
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

-- The release's own visibility does not describe its fallback destination.
create or replace function public.release_queue() returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select coalesce(jsonb_agg(to_jsonb(r)||jsonb_build_object(
    'project_name',p.name,'resolved_url',coalesce(r.url,repo.url),
    'repository_visibility',case when r.url is null then repo.visibility end)
    order by r.state,r.planned_date nulls last,r.id),'[]')
  from project_data.releases r
  join project_data.projects p on p.owner_id=r.owner_id and p.id=r.project_id
  left join project_data.repositories repo on repo.owner_id=r.owner_id and repo.project_id=r.project_id and repo.id=r.repository_id
  where p.archived_at is null
$$;
