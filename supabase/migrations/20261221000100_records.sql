-- Only public is exposed by PostgREST. The invoker functions and views run with
-- the caller's grants and RLS. Keep project_data out of the API schema list.
create schema project_data;
revoke all on schema project_data from public, anon, authenticated, service_role;
grant usage on schema project_data to authenticated;
revoke create on schema public from public, anon, authenticated;
grant usage on schema public to authenticated;
alter default privileges in schema project_data revoke execute on functions from public;
alter default privileges in schema project_data revoke all on tables from public, anon, authenticated, service_role;

create type public.work_status as enum ('Draft','Planned','In Progress','On Hold','Completed','Cancelled');
create type public.work_priority as enum ('Low','Normal','High','Urgent');
create type public.repository_structure as enum ('None','Single Project','Monorepo','Multiple Repositories');
create type public.visibility as enum ('Public','Unlisted','Private');
create type public.release_state as enum ('Planned','Ready','Live','Retired');
create type public.link_kind as enum ('Conversation','Design','Documentation','Reference');

create function project_data.clean_text(v text) returns text
language sql immutable strict parallel safe security invoker set search_path = ''
as $$ select nullif(regexp_replace(v, '^[[:space:]]+|[[:space:]]+$', '', 'g'), '') $$;

-- Retain the first display spelling and order within a list.
create function project_data.labels(v text[]) returns text[]
language sql immutable parallel safe security invoker set search_path = ''
as $$
  select coalesce(array_agg(label order by position), '{}'::text[]) from (
    select distinct on (lower(label)) label, position from (
      select project_data.clean_text(t) label, position
      from unnest(v) with ordinality as u(t,position)
    ) x where label is not null order by lower(label), position
  ) s
$$;

-- Only absolute web URLs, no userinfo, backslashes or whitespace.
create function project_data.web_url(v text) returns boolean
language sql immutable strict parallel safe security invoker set search_path = ''
as $$
  select v ~* '^https?://([a-z0-9]([a-z0-9.-]*[a-z0-9])?|\[[a-f0-9:]+\])(:[0-9]{1,5})?([/?#][^[:space:][:cntrl:]]*)?$'
    and strpos(v,chr(92)) = 0
$$;

create table project_data.projects (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users on delete cascade,
  name text not null check (project_data.clean_text(name) is not null and name = project_data.clean_text(name)),
  project_date date not null default current_date,
  description text,
  kind text,
  client text,
  priority public.work_priority not null default 'Normal',
  status public.work_status not null default 'Draft',
  favorite boolean not null default false,
  next_action text,
  target_date date,
  categories text[] not null default '{}',
  tags text[] not null default '{}',
  structure public.repository_structure not null default 'None',
  platforms text[] not null default '{}',
  ai_tools text[] not null default '{}',
  models text[] not null default '{}',
  ides text[] not null default '{}',
  stack text[] not null default '{}',
  archived_at timestamptz,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_activity_at timestamptz not null default now(),
  unique(owner_id,id)
);

create table project_data.notes (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  project_id uuid not null,
  title text,
  body text not null check (project_data.clean_text(body) is not null),
  note_date date not null default current_date,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key(owner_id,project_id) references project_data.projects(owner_id,id) on delete cascade
);

create table project_data.prompt_versions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  project_id uuid not null,
  version integer not null check (version > 0),
  body text not null check (project_data.clean_text(body) is not null),
  summary text,
  tool text,
  created_at timestamptz not null default now(),
  foreign key(owner_id,project_id) references project_data.projects(owner_id,id) on delete cascade,
  unique(owner_id,project_id,version)
);

create table project_data.links (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  project_id uuid not null,
  kind public.link_kind not null default 'Conversation',
  label text not null check (project_data.clean_text(label) is not null),
  url text not null check (project_data.web_url(url)),
  original boolean not null default false check (not original or kind = 'Conversation'),
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key(owner_id,project_id) references project_data.projects(owner_id,id) on delete cascade
);
create unique index one_original on project_data.links(owner_id,project_id) where original;

create table project_data.repositories (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  project_id uuid not null,
  label text not null check (project_data.clean_text(label) is not null),
  url text not null check (project_data.web_url(url)),
  visibility public.visibility not null default 'Private',
  default_branch text,
  is_primary boolean not null default false,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key(owner_id,project_id) references project_data.projects(owner_id,id) on delete cascade,
  unique(owner_id,project_id,id)
);
create unique index one_primary on project_data.repositories(owner_id,project_id) where is_primary;

create table project_data.releases (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  project_id uuid not null,
  label text not null check (project_data.clean_text(label) is not null),
  channel text not null check (project_data.clean_text(channel) is not null),
  format text,
  visibility public.visibility not null default 'Private',
  state public.release_state not null default 'Planned',
  planned_date date,
  actual_date date,
  url text check (project_data.web_url(url)),
  version text,
  repository_id uuid,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key(owner_id,project_id) references project_data.projects(owner_id,id) on delete cascade,
  foreign key(owner_id,project_id,repository_id) references project_data.repositories(owner_id,project_id,id)
);

create table project_data.saved_filters (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users on delete cascade,
  name text not null check (project_data.clean_text(name) is not null),
  filters jsonb not null default '{}' check (jsonb_typeof(filters) = 'object'),
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index filter_names on project_data.saved_filters(owner_id,lower(name));

-- No copies of private text here. A retried commit returns the original ID.
create table project_data.write_receipts (
  owner_id uuid not null default auth.uid() references auth.users on delete cascade,
  request_id uuid not null,
  fingerprint bytea not null,
  record_id uuid not null,
  created_at timestamptz not null default now(),
  primary key(owner_id,request_id)
);

create index project_activity on project_data.projects(owner_id,last_activity_at desc,id) where archived_at is null;
create index project_name on project_data.projects(owner_id,lower(name),id);
create index project_workflow on project_data.projects(owner_id,status);
create index recent_notes on project_data.notes(owner_id,project_id,note_date desc,created_at desc);
create index project_links on project_data.links(owner_id,project_id);
create index project_releases on project_data.releases(owner_id,project_id,repository_id);
create index release_queue on project_data.releases(owner_id,state,planned_date,id);
create index release_channels on project_data.releases(owner_id,lower(channel),visibility);

do $$
declare tbl text;
begin
  foreach tbl in array array['projects','notes','prompt_versions','links','repositories','releases','saved_filters','write_receipts'] loop
    execute format('alter table project_data.%I enable row level security', tbl);
    execute format('revoke all on project_data.%I from public, anon, authenticated, service_role',tbl);
    execute format('create policy personal_data on project_data.%I for all to authenticated
      using (owner_id = (select auth.uid()) and not coalesce(((select auth.jwt()) ->> ''is_anonymous'')::boolean,false))
      with check (owner_id = (select auth.uid()) and not coalesce(((select auth.jwt()) ->> ''is_anonymous'')::boolean,false))',tbl);
    execute format('grant select, insert on project_data.%I to authenticated',tbl);
    if tbl not in ('prompt_versions','write_receipts') then
      execute format('grant update on project_data.%I to authenticated',tbl);
      if tbl <> 'projects' then
        execute format('grant delete on project_data.%I to authenticated',tbl);
      end if;
    end if;
    if tbl <> 'write_receipts' then
      execute format('create view public.%I with (security_invoker = true) as select * from project_data.%I',tbl,tbl);
      execute format('revoke all on public.%I from public, anon, authenticated, service_role',tbl);
      execute format('grant select on public.%I to authenticated',tbl);
    end if;
  end loop;
end
$$;
revoke all on all functions in schema project_data from public, anon, authenticated, service_role;
grant execute on all functions in schema project_data to authenticated;
