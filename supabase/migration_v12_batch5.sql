-- Batch 5: warehouse recount, pallet recovery, scan incidents, and compact pallet contents.
-- Run once after migration_v11_hotfix45.sql.

-- Negative count entries are explicit reversal movements created by app_undo_last_count.
alter table public.line_counts
  add column if not exists is_reversal boolean not null default false;
alter table public.line_exceptions
  add column if not exists is_reversal boolean not null default false;
alter table public.line_counts
  drop constraint if exists line_counts_qty_check;
alter table public.line_counts
  add constraint line_counts_qty_check check (qty <> 0);

create table if not exists public.count_undo_operations (
  tx_id             text primary key,
  work_id           text not null references public.works(work_id) on delete cascade,
  pallet_no         text not null references public.pallets(pallet_no) on delete cascade,
  checker_id        int not null references public.checkers(id),
  item              text not null,
  source_created_at timestamptz not null,
  result            jsonb not null,
  created_at        timestamptz not null default now()
);
create unique index if not exists count_undo_source_unique_idx
  on public.count_undo_operations(work_id, pallet_no, checker_id, item, source_created_at);
alter table public.count_undo_operations enable row level security;

create table if not exists public.scan_incidents (
  id          bigserial primary key,
  work_id     text not null references public.works(work_id) on delete cascade,
  pallet_no   text not null references public.pallets(pallet_no) on delete cascade,
  checker_id  int not null references public.checkers(id),
  incident    text not null check (incident in ('over_pick', 'mis_pick')),
  item        text,
  barcode     text not null default '',
  qty         numeric not null check (qty > 0 and qty = trunc(qty)),
  created_at  timestamptz not null default now()
);
create index if not exists scan_incidents_work_created_idx
  on public.scan_incidents(work_id, created_at desc);
create index if not exists scan_incidents_pallet_idx
  on public.scan_incidents(pallet_no, created_at desc);
alter table public.scan_incidents enable row level security;

-- Surface the WMS Pick state directly; do not expose or sort by location to the checker.
drop function if exists public.app_get_order_lines(text, text);
create function public.app_get_order_lines(p_token text, p_work_id text)
returns table(
  line_no int, item text, description text, image_url text, barcodes text[],
  counted numeric, damage numeric, not_found numeric,
  reviewed boolean, pick_status text)
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if public._session_checker_id(p_token) is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  return query
    select l.line_no, l.item, coalesce(i.description, ''),
           coalesce(i.image_url, ''),
           coalesce((select array_agg(b.barcode order by b.barcode)
                     from public.item_barcodes b where b.item = l.item), '{}'::text[]),
           coalesce(l.packed_qty, 0), l.damage_qty, l.nf_qty,
           coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
             >= coalesce(l.picked_qty, l.requested_qty),
           case when lower(l.pick_status) = 'closed' then 'Closed' else 'Open' end
    from public.lines l
    left join public.items i on i.item = l.item
    where l.work_id = p_work_id
    order by l.line_no;
end
$$;
revoke execute on function public.app_get_order_lines(text, text) from public, anon, authenticated;
grant execute on function public.app_get_order_lines(text, text) to anon, authenticated;

create or replace function public.app_pallet_contents(
  p_token text, p_work_id text, p_pallet_no text)
returns table(item text, qty numeric)
language plpgsql
security definer
set search_path = public
as $$
begin
  if public._session_checker_id(p_token) is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  return query
    select l.item, sum(c.qty)
    from public.pallets p
    join public.line_counts c on c.pallet_no = p.pallet_no
    join public.lines l on l.work_id = c.work_id and l.line_no = c.line_no
    where p.work_id = p_work_id and p.pallet_no = p_pallet_no
    group by l.item
    having sum(c.qty) <> 0
    order by l.item;
end
$$;
revoke all on function public.app_pallet_contents(text, text, text) from public, anon, authenticated;
grant execute on function public.app_pallet_contents(text, text, text) to anon, authenticated;

create or replace function public.app_pallet_summary(p_token text, p_work_id text)
returns table(pallet_no text, seq int, status text, units numeric, line_count bigint,
              created_at timestamptz, closed_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
begin
  if public._session_checker_id(p_token) is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  return query
    with line_totals as (
      select c.pallet_no, c.line_no, sum(c.qty) as qty
      from public.line_counts c
      where c.work_id = p_work_id
      group by c.pallet_no, c.line_no
    )
    select p.pallet_no, p.seq, p.status,
           coalesce(sum(t.qty), 0),
           count(t.line_no) filter (where t.qty <> 0),
           p.created_at, p.closed_at
    from public.pallets p
    left join line_totals t on t.pallet_no = p.pallet_no
    where p.work_id = p_work_id
    group by p.pallet_no, p.seq, p.status, p.created_at, p.closed_at
    order by p.seq;
end
$$;
revoke all on function public.app_pallet_summary(text, text) from public, anon, authenticated;
grant execute on function public.app_pallet_summary(text, text) to anon, authenticated;

create or replace function public.app_new_pallet(p_token text, p_work_id text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  w public.works%rowtype;
  pal public.pallets%rowtype;
  n int;
  newpal public.pallets%rowtype;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  select * into w from public.works where work_id = p_work_id for update;
  if not found then
    return jsonb_build_object('status', 'no_order');
  end if;
  if w.qc_approved_at is not null then
    return jsonb_build_object('status', 'approved');
  end if;
  if w.locked_by is distinct from cid then
    return jsonb_build_object('status', 'locked');
  end if;

  select * into pal from public.pallets
   where work_id = p_work_id and status = 'open'
   order by seq desc limit 1;
  if found then
    if not exists (select 1 from public.line_counts where pallet_no = pal.pallet_no)
       and not exists (select 1 from public.line_exceptions where pallet_no = pal.pallet_no)
       and not exists (select 1 from public.scan_incidents where pallet_no = pal.pallet_no) then
      return jsonb_build_object('status', 'empty', 'pallet_no', pal.pallet_no);
    end if;
    update public.pallets
       set status = 'closed', closed_by = cid, closed_at = now()
     where pallet_no = pal.pallet_no;
    perform public._log_event(p_work_id, pal.pallet_no, cid, 'pallet_closed');
  end if;

  update public.works
     set pallet_seq = pallet_seq + 1, lock_seen_at = now()
   where work_id = p_work_id
   returning pallet_seq into n;
  insert into public.pallets(pallet_no, work_id, seq, created_by)
  values (w.order_no || '-' || lpad(n::text, 5, '0'), p_work_id, n, cid)
  returning * into newpal;
  perform public._log_event(p_work_id, newpal.pallet_no, cid, 'pallet_created');
  return jsonb_build_object('status', 'ok', 'pallet_no', newpal.pallet_no);
end
$$;
revoke all on function public.app_new_pallet(text, text) from public, anon, authenticated;
grant execute on function public.app_new_pallet(text, text) to anon, authenticated;

create or replace function public.app_undo_last_count(
  p_token text, p_work_id text, p_item text, p_tx_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  cid int;
  admin_id int;
  w public.works%rowtype;
  source_created_at timestamptz;
  source_pallet text;
  source_checker int;
  result_json jsonb;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  admin_id := public._session_admin_id(p_token);
  if coalesce(btrim(p_tx_id), '') = '' or coalesce(btrim(p_item), '') = '' then
    return jsonb_build_object('status', 'invalid');
  end if;

  select result into result_json
  from public.count_undo_operations
  where tx_id = p_tx_id and work_id = p_work_id and item = p_item;
  if found then
    return result_json;
  end if;

  select * into w from public.works where work_id = p_work_id for update;
  if not found then
    return jsonb_build_object('status', 'no_order');
  end if;
  if w.qc_approved_at is not null then
    return jsonb_build_object('status', 'approved');
  end if;
  if admin_id is null and w.locked_by is distinct from cid then
    return jsonb_build_object('status', 'locked');
  end if;

  select result into result_json
  from public.count_undo_operations
  where tx_id = p_tx_id and work_id = p_work_id and item = p_item;
  if found then
    return result_json;
  end if;

  select candidate.created_at, candidate.pallet_no, candidate.checker_id
    into source_created_at, source_pallet, source_checker
  from (
    select c.created_at, c.pallet_no, c.checker_id, c.id as row_id
      from public.line_counts c
      join public.lines l on l.work_id = c.work_id and l.line_no = c.line_no
     where c.work_id = p_work_id and l.item = p_item and not c.is_reversal
       and (admin_id is not null or c.checker_id = cid)
       and not exists (
         select 1 from public.count_undo_operations u
         where u.work_id = c.work_id and u.pallet_no = c.pallet_no
           and u.checker_id = c.checker_id and u.item = l.item
           and u.source_created_at = c.created_at)
    union all
    select e.created_at, e.pallet_no, e.checker_id, e.id as row_id
      from public.line_exceptions e
      join public.lines l on l.work_id = e.work_id and l.line_no = e.line_no
     where e.work_id = p_work_id and l.item = p_item
       and e.pallet_no is not null
       and not e.is_reversal
       and (admin_id is not null or e.checker_id = cid)
       and not exists (
         select 1 from public.count_undo_operations u
         where u.work_id = e.work_id and u.pallet_no = e.pallet_no
           and u.checker_id = e.checker_id and u.item = l.item
           and u.source_created_at = e.created_at)
  ) candidate
  order by candidate.created_at desc, candidate.row_id desc
  limit 1;

  if source_created_at is null then
    return jsonb_build_object('status', 'no_count');
  end if;

  if exists (
    select 1
    from public.lines l
    where l.work_id = p_work_id and l.item = p_item
      and (
        coalesce(l.packed_qty, 0) - coalesce((
          select sum(c.qty) from public.line_counts c
          where c.work_id = p_work_id and c.line_no = l.line_no
            and c.pallet_no = source_pallet and c.checker_id = source_checker
            and c.created_at = source_created_at and not c.is_reversal
        ), 0) < 0
        or l.nf_qty - coalesce((
          select sum(e.delta) from public.line_exceptions e
          where e.work_id = p_work_id and e.line_no = l.line_no
            and e.pallet_no = source_pallet and e.checker_id = source_checker
            and e.created_at = source_created_at and e.reason = 'not_found'
        ), 0) < 0
        or l.damage_qty - coalesce((
          select sum(e.delta) from public.line_exceptions e
          where e.work_id = p_work_id and e.line_no = l.line_no
            and e.pallet_no = source_pallet and e.checker_id = source_checker
            and e.created_at = source_created_at and e.reason = 'damage'
        ), 0) < 0
      )
  ) then
    raise exception 'undo_inconsistent';
  end if;

  insert into public.line_counts(
    work_id, line_no, pallet_no, qty, checker_id, client_ts, is_reversal)
  select c.work_id, c.line_no, c.pallet_no, -c.qty, cid, now(), true
  from public.line_counts c
  join public.lines l on l.work_id = c.work_id and l.line_no = c.line_no
  where c.work_id = p_work_id and l.item = p_item
    and c.pallet_no = source_pallet and c.checker_id = source_checker
    and c.created_at = source_created_at and not c.is_reversal;

  insert into public.line_exceptions(
    work_id, line_no, reason, delta, checker_id, pallet_no, client_ts, is_reversal)
  select e.work_id, e.line_no, e.reason, -e.delta, cid, e.pallet_no, now(), true
  from public.line_exceptions e
  join public.lines l on l.work_id = e.work_id and l.line_no = e.line_no
  where e.work_id = p_work_id and l.item = p_item
    and e.pallet_no = source_pallet and e.checker_id = source_checker
    and e.created_at = source_created_at;

  with count_deltas as (
    select c.line_no, sum(c.qty) as qty
    from public.line_counts c
    join public.lines l on l.work_id = c.work_id and l.line_no = c.line_no
    where c.work_id = p_work_id and l.item = p_item
      and c.pallet_no = source_pallet and c.checker_id = source_checker
      and c.created_at = source_created_at and not c.is_reversal
    group by c.line_no
  ), exception_deltas as (
    select e.line_no,
           sum(e.delta) filter (where e.reason = 'not_found') as nf,
           sum(e.delta) filter (where e.reason = 'damage') as damage
    from public.line_exceptions e
    join public.lines l on l.work_id = e.work_id and l.line_no = e.line_no
    where e.work_id = p_work_id and l.item = p_item
      and e.pallet_no = source_pallet and e.checker_id = source_checker
      and e.created_at = source_created_at and not e.is_reversal
    group by e.line_no
  ), deltas as (
    select coalesce(c.line_no, e.line_no) as line_no,
           coalesce(c.qty, 0) as qty,
           coalesce(e.nf, 0) as nf,
           coalesce(e.damage, 0) as damage
    from count_deltas c full join exception_deltas e using (line_no)
  )
  update public.lines l
     set packed_qty = coalesce(l.packed_qty, 0) - d.qty,
         nf_qty = l.nf_qty - d.nf,
         damage_qty = l.damage_qty - d.damage,
         packed_by = cid,
         packed_at = now()
    from deltas d
   where l.work_id = p_work_id and l.line_no = d.line_no
     and coalesce(l.packed_qty, 0) - d.qty >= 0
     and l.nf_qty - d.nf >= 0
     and l.damage_qty - d.damage >= 0;

  perform public._refresh_work_counts(p_work_id);
  if admin_id is null then
    update public.works set lock_seen_at = now() where work_id = p_work_id;
  end if;
  result_json := jsonb_build_object(
    'status', 'ok', 'item', p_item, 'pallet_no', source_pallet);
  insert into public.count_undo_operations(
    tx_id, work_id, pallet_no, checker_id, item, source_created_at, result)
  values (
    p_tx_id, p_work_id, source_pallet, source_checker,
    p_item, source_created_at, result_json);
  perform public._log_event(
    p_work_id, source_pallet, cid, 'count_undone',
    jsonb_build_object('item', p_item, 'tx_id', p_tx_id,
                       'source_created_at', source_created_at));
  return result_json;
end
$$;
revoke all on function public.app_undo_last_count(text, text, text, text) from public, anon, authenticated;
grant execute on function public.app_undo_last_count(text, text, text, text) to anon, authenticated;

create or replace function public.app_reopen_last_pallet(p_token text, p_work_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  cid int;
  admin_id int;
  w public.works%rowtype;
  last_closed public.pallets%rowtype;
  open_pallet public.pallets%rowtype;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  admin_id := public._session_admin_id(p_token);
  select * into w from public.works where work_id = p_work_id for update;
  if not found then
    return jsonb_build_object('status', 'no_order');
  end if;
  if w.qc_approved_at is not null then
    return jsonb_build_object('status', 'approved');
  end if;
  if admin_id is null and w.locked_by is distinct from cid then
    return jsonb_build_object('status', 'locked');
  end if;

  select * into last_closed
  from public.pallets
  where work_id = p_work_id and status = 'closed'
  order by seq desc
  limit 1
  for update;
  if not found then
    return jsonb_build_object('status', 'no_closed_pallet');
  end if;
  if admin_id is null
     and (last_closed.closed_by is distinct from cid
          or last_closed.closed_at < now() - interval '5 minutes') then
    return jsonb_build_object('status', 'window_expired');
  end if;

  select * into open_pallet from public.pallets
  where work_id = p_work_id and status = 'open'
  order by seq desc limit 1 for update;
  if found then
    if admin_id is null and exists (
      select 1 from public.line_counts where pallet_no = open_pallet.pallet_no
      union all
      select 1 from public.line_exceptions where pallet_no = open_pallet.pallet_no
      union all
      select 1 from public.scan_incidents where pallet_no = open_pallet.pallet_no
    ) then
      return jsonb_build_object('status', 'current_pallet_not_empty');
    end if;
    update public.pallets
       set status = 'closed', closed_by = cid, closed_at = now()
     where pallet_no = open_pallet.pallet_no;
    perform public._log_event(
      p_work_id, open_pallet.pallet_no, cid, 'empty_pallet_closed_for_reopen');
  end if;

  update public.pallets
     set status = 'open', closed_by = null, closed_at = null
   where pallet_no = last_closed.pallet_no;
  update public.works set lock_seen_at = now() where work_id = p_work_id;
  perform public._log_event(
    p_work_id, last_closed.pallet_no, cid, 'pallet_reopened',
    jsonb_build_object('previous_closed_at', last_closed.closed_at));
  return jsonb_build_object('status', 'ok', 'pallet_no', last_closed.pallet_no);
end
$$;
revoke all on function public.app_reopen_last_pallet(text, text) from public, anon, authenticated;
grant execute on function public.app_reopen_last_pallet(text, text) to anon, authenticated;

create or replace function public.app_log_scan_incident(
  p_token text, p_work_id text, p_incident text,
  p_item text, p_barcode text, p_qty numeric)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  cid int;
  admin_id int;
  w public.works%rowtype;
  pal public.pallets%rowtype;
  incident_id bigint;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  admin_id := public._session_admin_id(p_token);
  if coalesce(p_incident, '') not in ('over_pick', 'mis_pick')
     or p_qty is null or p_qty <= 0 or p_qty <> trunc(p_qty) then
    return jsonb_build_object('status', 'invalid');
  end if;

  select * into w from public.works where work_id = p_work_id for update;
  if not found then
    return jsonb_build_object('status', 'no_order');
  end if;
  if w.qc_approved_at is not null then
    return jsonb_build_object('status', 'approved');
  end if;
  if admin_id is null and w.locked_by is distinct from cid then
    return jsonb_build_object('status', 'locked');
  end if;
  if p_incident = 'over_pick' and not exists (
    select 1 from public.lines where work_id = p_work_id and item = p_item
  ) then
    return jsonb_build_object('status', 'no_line');
  end if;
  if p_incident = 'mis_pick' and coalesce(btrim(p_barcode), '') = '' then
    return jsonb_build_object('status', 'invalid');
  end if;

  select * into pal from public.pallets
  where work_id = p_work_id and status = 'open'
  order by seq desc limit 1;
  if not found then
    return jsonb_build_object('status', 'no_pallet');
  end if;

  insert into public.scan_incidents(
    work_id, pallet_no, checker_id, incident, item, barcode, qty)
  values (
    p_work_id, pal.pallet_no, cid, p_incident,
    nullif(btrim(p_item), ''), coalesce(btrim(p_barcode), ''), p_qty)
  returning id into incident_id;
  update public.works set lock_seen_at = now() where work_id = p_work_id;
  perform public._log_event(
    p_work_id, pal.pallet_no, cid, p_incident,
    jsonb_build_object('item', p_item, 'barcode', p_barcode,
                       'qty', p_qty, 'incident_id', incident_id));
  return jsonb_build_object(
    'status', 'ok', 'incident_id', incident_id, 'pallet_no', pal.pallet_no);
end
$$;
revoke all on function public.app_log_scan_incident(text, text, text, text, text, numeric)
  from public, anon, authenticated;
grant execute on function public.app_log_scan_incident(text, text, text, text, text, numeric)
  to anon, authenticated;

-- Keep structured scan incidents and reversal flags in the SQL Server archive before deletion.
drop function if exists public.archive_delete_work(text, jsonb, int, int, int, int);
drop function if exists public.archive_delete_work(text, jsonb, bigint, bigint, bigint, bigint);
create or replace function public.archive_delete_work(
  p_work_id text,
  p_line_snapshot jsonb,
  p_count_rows int,
  p_exception_rows int,
  p_event_rows int,
  p_pallet_rows int,
  p_incident_rows int)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  w public.works%rowtype;
  current_snapshot jsonb;
  actual_counts bigint;
  actual_exceptions bigint;
  actual_events bigint;
  actual_pallets bigint;
  actual_incidents bigint;
begin
  if coalesce(btrim(p_work_id), '') = ''
     or jsonb_typeof(p_line_snapshot) is distinct from 'array'
     or p_count_rows < 0 or p_exception_rows < 0
     or p_event_rows < 0 or p_pallet_rows < 0 or p_incident_rows < 0 then
    return false;
  end if;

  select * into w from public.works where work_id = p_work_id for update;
  if not found or w.qc_approved_at is null
     or exists (select 1 from public.archived_works where work_id = p_work_id)
     or (w.locked_by is not null and
         (w.lock_seen_at is null or w.lock_seen_at > now() - public._lock_ttl()))
     or exists (
       select 1 from public.lines l
       where l.work_id = p_work_id
         and coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
             < coalesce(l.picked_qty, l.requested_qty)
     ) then
    return false;
  end if;

  perform 1 from public.lines where work_id = p_work_id for update;
  select coalesce(jsonb_agg(jsonb_build_object(
           'line_no', line_no,
           'item', item,
           'location', location,
           'requested_qty', requested_qty,
           'pick_status', pick_status,
           'picked_qty', picked_qty,
           'packed_qty', packed_qty,
           'packed_by', packed_by,
           'damage_qty', damage_qty,
           'nf_qty', nf_qty
         ) order by line_no), '[]'::jsonb)
    into current_snapshot
    from public.lines where work_id = p_work_id;
  if current_snapshot is distinct from p_line_snapshot then
    return false;
  end if;

  select count(*) into actual_counts from public.line_counts where work_id = p_work_id;
  select count(*) into actual_exceptions from public.line_exceptions where work_id = p_work_id;
  select count(*) into actual_events from public.order_events where work_id = p_work_id;
  select count(*) into actual_pallets from public.pallets where work_id = p_work_id;
  select count(*) into actual_incidents from public.scan_incidents where work_id = p_work_id;
  if actual_counts <> p_count_rows or actual_exceptions <> p_exception_rows
     or actual_events <> p_event_rows or actual_pallets <> p_pallet_rows
     or actual_incidents <> p_incident_rows then
    return false;
  end if;

  insert into public.archived_works(work_id, order_no)
  values (p_work_id, w.order_no);
  delete from public.order_events where work_id = p_work_id;
  delete from public.scan_incidents where work_id = p_work_id;
  delete from public.line_exceptions where work_id = p_work_id;
  delete from public.line_counts where work_id = p_work_id;
  delete from public.pallets where work_id = p_work_id;
  delete from public.lines where work_id = p_work_id;
  delete from public.works where work_id = p_work_id;
  return true;
end
$$;
revoke all on function public.archive_delete_work(text, jsonb, int, int, int, int, int)
  from public, anon, authenticated;
grant execute on function public.archive_delete_work(text, jsonb, int, int, int, int, int)
  to service_role;

notify pgrst, 'reload schema';
