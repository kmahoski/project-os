-- Stop common accidental credential pastes even when a Data API caller skips
-- client-side validation. Never include the matched value in an exception.
create function project_data.protect_private_text() returns trigger
language plpgsql security invoker set search_path = ''
as $$
declare
  entry text;
begin
  for entry in select val from jsonb_each_text(to_jsonb(new)) as t(key,val)
    where val is not null and length(val) >= 16
  loop
    if entry ~* $key$(\m(sb_secret_|sk-|sk_live_|rk_live_|gh[pousr]_|github_pat_|npm_|xox[baprs]-|AIza)[a-z0-9_-]{16,}|\mAKIA[A-Z0-9]{16}\M|\mbearer[[:space:]]+[a-z0-9._~+/=-]{16,}|\meyJ[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}|-----BEGIN ([A-Z0-9]+ )?PRIVATE KEY-----|(api[_-]?key|access[_-]?token|client[_-]?secret)["']?[[:space:]]*[:=][[:space:]]*["']?[a-z0-9_-]{20,})$key$ then
      raise exception using errcode='PT422',message='Remove credentials before saving';
    end if;
  end loop;
  return new;
end
$$;

revoke all on function project_data.protect_private_text() from public, anon, authenticated, service_role;
do $$
declare tbl text;
begin
  foreach tbl in array array['projects','notes','prompt_versions','links','repositories','releases','saved_filters'] loop
    execute format('create trigger guard_private_text before insert or update on project_data.%I
                    for each row execute function project_data.protect_private_text()', tbl);
  end loop;
end
$$;

-- Keep all calendar dates representable as YYYY-MM-DD in both clients.
alter table project_data.projects
  add constraint project_calendar_day check (project_date between date '0001-01-01' and date '9999-12-31'),
  add constraint target_calendar_day check (target_date between date '0001-01-01' and date '9999-12-31');
alter table project_data.notes
  add constraint note_calendar_day check (note_date between date '0001-01-01' and date '9999-12-31');
alter table project_data.releases
  add constraint planned_calendar_day check (planned_date between date '0001-01-01' and date '9999-12-31'),
  add constraint actual_calendar_day check (actual_date between date '0001-01-01' and date '9999-12-31');

create or replace function project_data.web_url(v text) returns boolean
language sql immutable strict parallel safe security invoker set search_path = ''
as $$
  select v ~* '^https?://([a-z0-9]([a-z0-9.-]*[a-z0-9])?|\[[a-f0-9:]+\])(:[0-9]{1,5})?([/?#][^[:space:][:cntrl:]]*)?$'
    and strpos(v,chr(92)) = 0
    and coalesce(substring(lower(v) from '^https?://(?:[^:/?#]+|\[[^]]+\]):([0-9]{1,5})(?:[/?#]|$)')::integer,443) between 1 and 65535
$$;
