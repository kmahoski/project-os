-- Target dates are independent of release schedules. Keep the search and saved-view
-- signatures, invoker rights, receipts and existing policies intact.
create or replace function project_data.valid_filters(f jsonb) returns boolean
language sql stable security invoker set search_path = ''
as $$
  select case when jsonb_typeof(f) = 'object' then not exists (
    select from jsonb_each(f) e where not case
    when e.key = 'query' then jsonb_typeof(e.value) = 'string'
    when e.key = 'target' and jsonb_typeof(e.value) = 'array' then not exists (
      select from jsonb_array_elements(e.value) t(v)
      where jsonb_typeof(t.v) <> 'string' or t.v #>> '{}' not in
        ('Open targets','Overdue','Today','Next 7 days','No target'))
    when e.key in ('favorite','archived','deep','words') then jsonb_typeof(e.value) = 'boolean'
    when e.key in ('kind','client','status','priority','structure','categories','tags','platforms','ai_tools','models','ides','stack',
      'channel','state','visibility','repository_visibility','publication') and jsonb_typeof(e.value) = 'array'
      then not exists(select from jsonb_array_elements(e.value) t(v) where jsonb_typeof(t.v) <> 'string')
    else false end
  ) else false end
$$;

create or replace function public.search_projects(
  p_filters jsonb default '{}', p_sort text default 'activity', p_desc boolean default true,
  p_offset integer default 0, p_limit integer default 40
) returns jsonb stable language plpgsql security invoker set search_path = ''
as $$
declare
  q text := lower(normalize(coalesce(project_data.clean_text(p_filters->>'query'),'')));
  terms text[];
  local_day date;
begin
  -- A saved view contains the window, never a snapshot of the device clock.
  if jsonb_typeof(p_filters) is distinct from 'object' then
    raise exception using errcode='22023',message='Invalid search options';
  end if;
  if not project_data.valid_filters(p_filters - '_today')
    or p_sort is null or p_desc is null or p_sort not in ('name','activity','status','kind','date','target','publication','priority','stack')
    or p_offset < 0 or p_limit not between 1 and 200 or p_offset is null or p_limit is null then
    raise exception using errcode='22023',message='Invalid search options';
  end if;
  if p_filters ? '_today' or p_filters->'target' ?| array['Today','Overdue','Next 7 days'] then
    if coalesce(p_filters->>'_today','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      or not pg_input_is_valid(p_filters->>'_today','date') then
      raise exception using errcode='22023',message='Expected a local calendar day for the target filter';
    end if;
    local_day := (p_filters->>'_today')::date;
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
        -- Keep inactive records available for sorting, but never count a
        -- completed or cancelled project as unfinished work.
        and (coalesce(p_filters->'target','[]')='[]' or
          (p.status not in ('Completed','Cancelled') and project_data.matches(p_filters->'target',
            case when p.target_date is not null then 'Open targets' else 'No target' end,
            case when p.target_date < local_day then 'Overdue' end,
            case when p.target_date = local_day then 'Today' end,
            case when p.target_date between local_day and local_day + 6 then 'Next 7 days' end)))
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
        case when p_sort='target' and p_desc then target_date end desc nulls last,
        case when p_sort='target' and not p_desc then target_date end nulls last,
        case when p_sort='target' then lower(name) end,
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
