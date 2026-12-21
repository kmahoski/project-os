-- A response can be lost after an update commits. Another editor can
-- then advance the same record again. Check the original receipt without
-- resubmitting any content or disclosing another owner's writes.
create function public.write_confirmed(p_request_id uuid, p_id uuid)
returns boolean language sql stable security invoker set search_path = ''
as $$
  select exists (
    select from project_data.write_receipts
    where owner_id = (select auth.uid())
      and request_id = p_request_id and record_id = p_id
  )
$$;
revoke all on function public.write_confirmed from public, anon, authenticated, service_role;
grant execute on function public.write_confirmed to authenticated;
