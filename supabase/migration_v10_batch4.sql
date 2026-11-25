-- Batch 4 migration: Idempotency (tx_id), Server-side Blind Count (Recount First),
-- and SKU-grouped work counters matching CardPage.
-- Run once in Supabase SQL Editor after migration_v9_batch3.sql (idempotent).

-- ===== 1. Idempotency table for app_confirm_item_count =====
create table if not exists public.confirm_tx (
  tx_id      text primary key,
  work_id    text not null,
  item       text not null,
  result     jsonb not null,
  created_at timestamptz not null default now()
);
create index if not exists confirm_tx_created_idx on public.confirm_tx(created_at);
alter table public.confirm_tx enable row level security;

-- ===== 2. Unify _refresh_work_counts by SKU (matching Line.groupByItem) =====
create or replace function public._refresh_work_counts(p_work_id text)
returns void
language sql
security definer
set search_path = public
as $$
  update public.works w
     set total_lines    = coalesce(a.total, 0),
         reviewed_lines = coalesce(a.reviewed, 0),
         shortage_lines = coalesce(a.shortc, 0)
    from (
      with by_sku as (
        select l.item,
               bool_and(
                 coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
                 >= coalesce(l.picked_qty, l.requested_qty)
               ) as is_reviewed,
               bool_or(l.damage_qty + l.nf_qty > 0) as has_short
          from public.lines l
         where l.work_id = p_work_id
         group by l.item
      )
      select count(*)::int as total,
             count(*) filter (where is_reviewed)::int as reviewed,
             count(*) filter (where has_short)::int as shortc
        from by_sku
    ) a
   where w.work_id = p_work_id;
$$;
revoke all on function public._refresh_work_counts(text) from public, anon, authenticated;

-- Backfill existing works counters by SKU
update public.works w
   set total_lines    = coalesce(a.total, 0),
       reviewed_lines = coalesce(a.reviewed, 0),
       shortage_lines = coalesce(a.shortc, 0)
  from (
    with by_sku as (
      select l.work_id as wid,
             l.item,
             bool_and(
               coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
               >= coalesce(l.picked_qty, l.requested_qty)
             ) as is_reviewed,
             bool_or(l.damage_qty + l.nf_qty > 0) as has_short
        from public.lines l
       group by l.work_id, l.item
    )
    select wid,
           count(*)::int as total,
           count(*) filter (where is_reviewed)::int as reviewed,
           count(*) filter (where has_short)::int as shortc
      from by_sku
     group by wid
  ) a
 where w.work_id = a.wid;

-- ===== 3. Update app_confirm_item_count with p_tx_id & p_recount (Blind Count) =====
drop function if exists public.app_confirm_item_count(text, text, text, numeric, numeric, numeric, timestamptz);
create function public.app_confirm_item_count(
  p_token text,
  p_work_id text,
  p_item text,
  p_qty numeric,
  p_nf numeric default 0,
  p_damage numeric default 0,
  p_client_ts timestamptz default now(),
  p_tx_id text default null,
  p_recount boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  prev_res jsonb;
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
  res jsonb;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;

  if p_tx_id is not null and btrim(p_tx_id) <> '' then
    select result into prev_res from public.confirm_tx where tx_id = p_tx_id;
    if found then
      return prev_res;
    end if;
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
    if not coalesce(p_recount, false) then
      return jsonb_build_object('status', 'recount');
    end if;
    return jsonb_build_object('status', 'over', 'available', available);
  end if;

  clear_total := least(nf_total, p_qty);
  gap := expected - packed - p_qty - damage_total - (nf_total - clear_total);
  if gap > 0 then
    if p_nf + p_damage <> gap then
      if not coalesce(p_recount, false) and p_nf = 0 and p_damage = 0 then
        return jsonb_build_object('status', 'recount');
      end if;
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

  perform public._refresh_work_counts(p_work_id);

  res := jsonb_build_object(
    'status', 'ok',
    'pallet_no', pal.pallet_no,
    'cleared_nf', clear_total);

  if p_tx_id is not null and btrim(p_tx_id) <> '' then
    insert into public.confirm_tx(tx_id, work_id, item, result)
    values (p_tx_id, p_work_id, p_item, res)
    on conflict (tx_id) do nothing;
  end if;

  return res;
end
$$;

revoke execute on function public.app_confirm_item_count(text, text, text, numeric, numeric, numeric, timestamptz, text, boolean) from public, anon, authenticated;
grant  execute on function public.app_confirm_item_count(text, text, text, numeric, numeric, numeric, timestamptz, text, boolean) to anon, authenticated;

notify pgrst, 'reload schema';
