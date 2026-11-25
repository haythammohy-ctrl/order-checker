-- Batch 2 migration (run once in Supabase SQL Editor; idempotent).
-- 1) Fix app_confirm_item_count allocation across multi-line SKUs with nf_qty.
-- 2) Fix app_pallet_detail negative not_found_qty and split-pallet double shortage.
-- 3) Use server created_at as official audit timestamp and replace OFFSET with keyset cursor pagination in exports.

-- ===== 1. Fix app_confirm_item_count =====
create or replace function public.app_confirm_item_count(
  p_pin text,
  p_work_id text,
  p_item text,
  p_qty numeric,
  p_nf numeric default 0,
  p_damage numeric default 0,
  p_client_ts timestamptz default now())
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  w public.works%rowtype;
  pal public.pallets%rowtype;
  l public.lines%rowtype;
  source_count bigint;
  expected numeric;
  packed numeric;
  damage_total numeric;
  nf_total numeric;
  available numeric;
  clear_total numeric;
  gap numeric;
  remaining_qty numeric;
  remaining_nf numeric;
  remaining_damage numeric;
  line_expected numeric;
  line_packed numeric;
  line_damage numeric;
  line_nf numeric;
  line_capacity numeric;
  line_gap numeric;
  take_qty numeric;
  clear_qty numeric;
  take_nf numeric;
  take_damage numeric;
begin
  cid := public._checker_id(p_pin);
  if cid is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  if coalesce(btrim(p_item), '') = ''
     or p_qty is null or p_qty < 0 or p_qty <> trunc(p_qty)
     or coalesce(p_nf, 0) < 0 or coalesce(p_nf, 0) <> trunc(coalesce(p_nf, 0))
     or coalesce(p_damage, 0) < 0
     or coalesce(p_damage, 0) <> trunc(coalesce(p_damage, 0)) then
    return jsonb_build_object('status', 'invalid');
  end if;
  p_nf := coalesce(p_nf, 0);
  p_damage := coalesce(p_damage, 0);

  select * into w
  from public.works
  where work_id = p_work_id
  for update;
  if not found then
    return jsonb_build_object('status', 'no_line');
  end if;
  if w.qc_approved_at is not null then
    return jsonb_build_object('status', 'approved');
  end if;

  if w.locked_by is distinct from cid then
    if w.locked_by is not null and w.lock_seen_at > now() - public._lock_ttl() then
      return jsonb_build_object('status', 'locked');
    end if;
    update public.works
       set locked_by = cid, locked_at = now(), lock_seen_at = now()
     where work_id = p_work_id;
    perform public._log_event(
      p_work_id, null, cid, 'lock_taken_over',
      jsonb_build_object('previous', w.locked_by));
  else
    update public.works set lock_seen_at = now()
     where work_id = p_work_id;
  end if;

  select * into pal
  from public.pallets
  where work_id = p_work_id and status = 'open'
  order by seq desc
  limit 1;
  if not found then
    return jsonb_build_object('status', 'no_pallet');
  end if;

  perform 1
  from public.lines
  where work_id = p_work_id and item = p_item
  order by line_no
  for update;

  select count(*),
         coalesce(sum(coalesce(picked_qty, requested_qty)), 0),
         coalesce(sum(coalesce(packed_qty, 0)), 0),
         coalesce(sum(damage_qty), 0),
         coalesce(sum(nf_qty), 0)
    into source_count, expected, packed, damage_total, nf_total
  from public.lines
  where work_id = p_work_id and item = p_item;

  if source_count = 0 then
    return jsonb_build_object('status', 'no_line');
  end if;

  available := expected - packed - damage_total;
  if p_qty > available then
    return jsonb_build_object('status', 'over', 'available', available);
  end if;

  clear_total := least(nf_total, p_qty);
  gap := expected - packed - p_qty - damage_total - (nf_total - clear_total);
  if gap > 0 then
    if p_nf + p_damage <> gap then
      return jsonb_build_object(
        'status', 'shortage',
        'expected', expected,
        'counted_total', packed + p_qty,
        'gap', gap);
    end if;
  elsif p_nf + p_damage <> 0 then
    return jsonb_build_object('status', 'invalid');
  end if;

  remaining_qty := p_qty;
  -- Pass 1A: clear existing NOT FOUND first on lines that actually hold nf_qty > 0.
  if clear_total > 0 then
    for l in
      select * from public.lines
      where work_id = p_work_id and item = p_item and nf_qty > 0
      order by line_no
    loop
      exit when remaining_qty <= 0;
      line_expected := coalesce(l.picked_qty, l.requested_qty);
      line_packed := coalesce(l.packed_qty, 0);
      line_damage := l.damage_qty;
      line_nf := l.nf_qty;
      line_capacity := greatest(line_expected - line_packed - line_damage, 0);
      take_qty := least(remaining_qty, line_nf, line_capacity);
      clear_qty := take_qty;

      if take_qty > 0 then
        insert into public.line_counts(
          work_id, line_no, pallet_no, qty, checker_id, client_ts)
        values (
          p_work_id, l.line_no, pal.pallet_no, take_qty, cid, p_client_ts);
        insert into public.line_exceptions(
          work_id, line_no, reason, delta, checker_id, pallet_no, client_ts)
        values (
          p_work_id, l.line_no, 'not_found', -clear_qty, cid, pal.pallet_no, p_client_ts);
        update public.lines
           set packed_qty = line_packed + take_qty,
               nf_qty = line_nf - clear_qty,
               packed_by = cid,
               packed_at = now()
         where work_id = p_work_id and line_no = l.line_no;
        remaining_qty := remaining_qty - take_qty;
      end if;
    end loop;
  end if;

  -- Pass 1B: allocate any remaining counted quantity across remaining line capacity.
  if remaining_qty > 0 then
    for l in
      select * from public.lines
      where work_id = p_work_id and item = p_item
      order by line_no
    loop
      exit when remaining_qty <= 0;
      line_expected := coalesce(l.picked_qty, l.requested_qty);
      line_packed := coalesce(l.packed_qty, 0);
      line_damage := l.damage_qty;
      line_capacity := greatest(line_expected - line_packed - line_damage, 0);
      take_qty := least(remaining_qty, line_capacity);

      if take_qty > 0 then
        insert into public.line_counts(
          work_id, line_no, pallet_no, qty, checker_id, client_ts)
        values (
          p_work_id, l.line_no, pal.pallet_no, take_qty, cid, p_client_ts);
        update public.lines
           set packed_qty = line_packed + take_qty,
               packed_by = cid,
               packed_at = now()
         where work_id = p_work_id and line_no = l.line_no;
        remaining_qty := remaining_qty - take_qty;
      end if;
    end loop;
  end if;
  if remaining_qty <> 0 then
    raise exception 'item_count_allocation_failed';
  end if;

  remaining_nf := p_nf;
  remaining_damage := p_damage;
  for l in
    select * from public.lines
    where work_id = p_work_id and item = p_item
    order by line_no
  loop
    line_expected := coalesce(l.picked_qty, l.requested_qty);
    line_packed := coalesce(l.packed_qty, 0);
    line_damage := l.damage_qty;
    line_nf := l.nf_qty;
    line_gap := greatest(line_expected - line_packed - line_damage - line_nf, 0);
    take_nf := least(remaining_nf, line_gap);
    line_gap := line_gap - take_nf;
    take_damage := least(remaining_damage, line_gap);

    if take_nf > 0 then
      insert into public.line_exceptions(
        work_id, line_no, reason, delta, checker_id, pallet_no, client_ts)
      values (
        p_work_id, l.line_no, 'not_found', take_nf, cid, pal.pallet_no, p_client_ts);
    end if;
    if take_damage > 0 then
      insert into public.line_exceptions(
        work_id, line_no, reason, delta, checker_id, pallet_no, client_ts)
      values (
        p_work_id, l.line_no, 'damage', take_damage, cid, pal.pallet_no, p_client_ts);
    end if;
    if take_nf > 0 or take_damage > 0 then
      update public.lines
         set nf_qty = nf_qty + take_nf,
             damage_qty = damage_qty + take_damage,
             packed_by = cid,
             packed_at = now()
       where work_id = p_work_id and line_no = l.line_no;
    end if;
    remaining_nf := remaining_nf - take_nf;
    remaining_damage := remaining_damage - take_damage;
  end loop;
  if remaining_nf <> 0 or remaining_damage <> 0 then
    raise exception 'item_exception_allocation_failed';
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'pallet_no', pal.pallet_no,
    'cleared_nf', clear_total);
end
$$;

-- ===== 2. Fix app_pallet_detail =====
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

-- ===== 3. Cursor-based pagination + Server created_at for Audit Exports =====
drop function if exists public.app_export_lines(text, int, int, int);
create function public.app_export_lines(
  p_pin text,
  p_days int default null,
  p_limit int default 1000,
  p_after_created_at timestamptz default null,
  p_after_work_id text default null,
  p_after_line_no int default null)
returns table(
  order_no text, store_name text, work_id text, line_no int, item text, description text,
  location text, requested_qty numeric, picked_qty numeric, packed_qty numeric,
  damage_qty numeric, nf_qty numeric, packed_by text, packed_at timestamptz, created_at timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._admin_id(p_pin) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
  select w.order_no, b.store_name, l.work_id, l.line_no, l.item, i.description,
         l.location, l.requested_qty, l.picked_qty, l.packed_qty,
         l.damage_qty, l.nf_qty, c.name, l.packed_at, w.created_at
  from public.lines l
  join public.works w on w.work_id = l.work_id
  left join public.branches b on b.order_no = upper(btrim(w.order_no))
  left join public.items i on i.item = l.item
  left join public.checkers c on c.id = l.packed_by
  where (p_days is null or w.created_at >= now() - make_interval(days => p_days))
    and (p_after_created_at is null
         or (w.created_at, l.work_id, l.line_no)
            > (p_after_created_at, p_after_work_id, p_after_line_no))
  order by w.created_at, l.work_id, l.line_no
  limit least(greatest(p_limit, 1), 1000);
end $$;

drop function if exists public.app_export_log(text, int, int, int);
create function public.app_export_log(
  p_pin text,
  p_days int default null,
  p_limit int default 1000,
  p_after_at timestamptz default null,
  p_after_ord int default null,
  p_after_id bigint default null)
returns table(
  at timestamptz, order_no text, store_name text, pallet_no text, line_no int, item text,
  kind text, qty numeric, by_name text, detail text, ev_ord int, ev_id bigint)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._admin_id(p_pin) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- Official audit timestamp is server-side created_at (not client_ts).
  return query
  with ev as (
    select x.created_at as at, x.work_id as wid, x.pallet_no as pno, x.line_no as lno,
           'count'::text as kind, x.qty as q, x.checker_id as cid, null::text as dt, 1 as ord, x.id as id
    from public.line_counts x
    union all
    select x.created_at, x.work_id, x.pallet_no, x.line_no, x.reason, x.delta, x.checker_id, null, 2, x.id
    from public.line_exceptions x
    union all
    select x.created_at, x.work_id, x.pallet_no, null::int, x.event, null::numeric, x.checker_id,
           x.detail::text, 3, x.id
    from public.order_events x
  )
  select ev.at, w.order_no, b.store_name, ev.pno, ev.lno, l.item, ev.kind, ev.q, c.name, ev.dt,
         ev.ord, ev.id
  from ev
  join public.works w on w.work_id = ev.wid
  left join public.branches b on b.order_no = upper(btrim(w.order_no))
  left join public.lines l on l.work_id = ev.wid and l.line_no = ev.lno
  left join public.checkers c on c.id = ev.cid
  where (p_days is null or w.created_at >= now() - make_interval(days => p_days))
    and (p_after_at is null
         or (ev.at, ev.ord, ev.id) > (p_after_at, p_after_ord, p_after_id))
  order by ev.at, ev.ord, ev.id
  limit least(greatest(p_limit, 1), 1000);
end $$;

revoke execute on function public.app_export_lines(text, int, int, timestamptz, text, int) from public, anon, authenticated;
revoke execute on function public.app_export_log(text, int, int, timestamptz, int, bigint) from public, anon, authenticated;
grant  execute on function public.app_export_lines(text, int, int, timestamptz, text, int) to anon, authenticated;
grant  execute on function public.app_export_log(text, int, int, timestamptz, int, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
