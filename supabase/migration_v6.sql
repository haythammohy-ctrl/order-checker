-- Reporting, pallet details, and user editing for v6.

create or replace function public.app_pallet_detail(p_pin text, p_work_id text)
returns table(
  pallet_no text, seq int, pallet_status text,
  line_no int, item text, description text, barcode text,
  requested_qty numeric, picked_qty numeric, reviewed_qty numeric,
  shortage_qty numeric, damage_qty numeric, not_found_qty numeric
)
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if public._checker_id(p_pin) is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  return query
  with counts as (
    select c.pallet_no, c.line_no,
           sum(c.qty) as counted_qty
    from public.line_counts c
    where c.work_id = p_work_id
    group by c.pallet_no, c.line_no
  ),
  exceptions as (
    select e.pallet_no, e.line_no,
           greatest(coalesce(sum(e.delta) filter (where e.reason = 'damage'), 0), 0) as damage,
           greatest(coalesce(sum(e.delta) filter (where e.reason = 'not_found'), 0), 0) as nf
    from public.line_exceptions e
    where e.work_id = p_work_id
    group by e.pallet_no, e.line_no
  )
  select p.pallet_no, p.seq, p.status,
         l.line_no, l.item, coalesce(i.description, ''),
         coalesce((select min(b.raw) from public.item_barcodes b where b.item = l.item), ''),
         l.requested_qty,
         coalesce(l.picked_qty, l.requested_qty),
         coalesce(c.counted_qty, 0)
           + coalesce(e.damage, 0)
           + case when l.nf_qty > 0 then least(coalesce(e.nf, 0), l.nf_qty) else 0 end,
         greatest(coalesce(l.picked_qty, l.requested_qty)
           - coalesce(l.packed_qty, 0) - l.damage_qty - l.nf_qty, 0),
         coalesce(e.damage, 0),
         case when l.nf_qty > 0 then least(coalesce(e.nf, 0), l.nf_qty) else 0 end
  from public.pallets p
  join public.lines l on l.work_id = p.work_id
  left join public.items i on i.item = l.item
  left join counts c on c.pallet_no = p.pallet_no and c.line_no = l.line_no
  left join exceptions e on e.pallet_no = p.pallet_no and e.line_no = l.line_no
  where p.work_id = p_work_id
    and (coalesce(c.counted_qty, 0) > 0
         or coalesce(e.damage, 0) > 0
         or (l.nf_qty > 0 and coalesce(e.nf, 0) > 0))
  order by p.seq, l.line_no;
end
$$;
revoke execute on function public.app_pallet_detail(text, text)
  from public, anon, authenticated;
grant execute on function public.app_pallet_detail(text, text)
  to anon, authenticated;

create or replace function public.app_order_report(p_pin text, p_work_id text)
returns table(
  line_no int, item text, description text, barcode text,
  requested_qty numeric, picked_qty numeric, packed_qty numeric,
  damage_qty numeric, not_found_qty numeric, shortage_qty numeric,
  reviewed_qty numeric, status text
)
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if public._checker_id(p_pin) is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  return query
  select l.line_no, l.item, coalesce(i.description, ''),
         coalesce((select min(b.raw) from public.item_barcodes b where b.item = l.item), ''),
         l.requested_qty, coalesce(l.picked_qty, l.requested_qty),
         coalesce(l.packed_qty, 0), l.damage_qty, l.nf_qty,
         greatest(coalesce(l.picked_qty, l.requested_qty)
           - coalesce(l.packed_qty, 0) - l.damage_qty - l.nf_qty, 0),
         coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty,
         case
           when coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
             >= coalesce(l.picked_qty, l.requested_qty) then 'reviewed'
           when coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty > 0 then 'partial'
           else 'pending'
         end
  from public.lines l
  left join public.items i on i.item = l.item
  where l.work_id = p_work_id
  order by l.line_no;
end
$$;
revoke execute on function public.app_order_report(text, text)
  from public, anon, authenticated;
grant execute on function public.app_order_report(text, text)
  to anon, authenticated;

create or replace function public.app_update_user(
  p_pin text, p_user_id int, p_name text, p_role text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  me int;
  other_admins int;
begin
  me := public._admin_id(p_pin);
  if me is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if coalesce(btrim(p_name), '') = '' then
    raise exception 'name_required' using errcode = '22023';
  end if;
  if p_role not in ('admin', 'checker') then
    raise exception 'role_invalid' using errcode = '22023';
  end if;
  if me = p_user_id and p_role <> 'admin' then
    raise exception 'self_role' using errcode = '22023';
  end if;
  update public.checkers
  set name = btrim(p_name), role = p_role
  where id = p_user_id;
end
$$;

create or replace function public.app_delete_user(p_pin text, p_user_id int)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  me int;
  active_admins int;
begin
  me := public._admin_id(p_pin);
  if me is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if me = p_user_id then
    raise exception 'self_deactivate' using errcode = '22023';
  end if;
  select count(*) into active_admins
  from public.checkers
  where active and role = 'admin';
  if exists (
    select 1 from public.checkers
    where id = p_user_id and active and role = 'admin'
  ) and active_admins <= 1 then
    raise exception 'last_admin' using errcode = '22023';
  end if;
  update public.checkers
  set active = false,
      name = case when name like '[Deleted]%' then name else '[Deleted] ' || name end
  where id = p_user_id;
end
$$;

revoke execute on function public.app_update_user(text, int, text, text)
  from public, anon, authenticated;
revoke execute on function public.app_delete_user(text, int)
  from public, anon, authenticated;
grant execute on function public.app_update_user(text, int, text, text)
  to anon, authenticated;
grant execute on function public.app_delete_user(text, int)
  to anon, authenticated;

notify pgrst, 'reload schema';
