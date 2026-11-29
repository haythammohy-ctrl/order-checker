-- Keyset pagination for the orders list. The cursor uses immutable sort keys:
-- newest first, then work_id.

drop function if exists public.app_list_orders(text, text, text, int);
create function public.app_list_orders(
  p_token text,
  p_status text default 'open',
  p_search text default '',
  p_limit int default 100,
  p_cursor_created_at timestamptz default null,
  p_cursor_work_id text default null)
returns table(
  work_id text, order_no text, store_name text,
  total_lines bigint, reviewed_lines bigint, shortage_lines bigint,
  damage_lines bigint, missing_lines bigint,
  locked_by_name text, locked_by_me boolean, created_at timestamptz,
  approved_at timestamptz, approved_by_name text)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;

  if num_nonnulls(p_cursor_created_at, p_cursor_work_id) not in (0, 2) then
    raise exception 'invalid cursor';
  end if;

  return query
  select w.work_id, w.order_no, b.store_name,
         w.total_lines::bigint, w.reviewed_lines::bigint,
         w.shortage_lines::bigint, w.damage_lines::bigint,
         w.missing_lines::bigint,
         case when w.locked_by is not null
                   and w.lock_seen_at > now() - public._lock_ttl()
              then checker.name end,
         coalesce(w.locked_by = cid
                  and w.lock_seen_at > now() - public._lock_ttl(), false),
         w.created_at, w.qc_approved_at, approver.name
    from public.works w
    left join public.branches b on b.order_no = upper(btrim(w.order_no))
    left join public.checkers checker on checker.id = w.locked_by
    left join public.checkers approver on approver.id = w.qc_approved_by
   where w.total_lines > 0
     and (p_status = 'all' or w.reviewed_lines < w.total_lines)
     and (coalesce(p_search, '') = ''
          or w.order_no ilike '%' || p_search || '%'
          or coalesce(b.store_name, '') ilike '%' || p_search || '%')
     and (
       p_cursor_created_at is null
       or w.created_at < p_cursor_created_at
       or (
         w.created_at = p_cursor_created_at
         and w.work_id > p_cursor_work_id
         )
     )
   order by w.created_at desc, w.work_id asc
   limit greatest(1, least(p_limit, 500));
end
$$;

revoke all on function public.app_list_orders(
  text, text, text, int, timestamptz, text
) from public, anon, authenticated;
grant execute on function public.app_list_orders(
  text, text, text, int, timestamptz, text
) to anon, authenticated;

notify pgrst, 'reload schema';
