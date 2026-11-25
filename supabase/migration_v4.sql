-- النسخة 4: كارت عدّ واحد لكل صنف حتى لو ظهر في أكثر من سطر Dynamics.
-- شغّله بعد schema.sql و migration_items.sql و migration_users.sql
-- و migration_v2.sql و migration_v3.sql.

alter table public.works
  add column if not exists requested_imported boolean not null default false,
  add column if not exists qc_approved_by int references public.checkers(id),
  add column if not exists qc_approved_at timestamptz;

update public.works w
set requested_imported = true
where not requested_imported
  and exists (select 1 from public.lines l where l.work_id = w.work_id);

create table if not exists public.archived_works (
  work_id text primary key,
  order_no text not null,
  archived_at timestamptz not null default now()
);
alter table public.archived_works enable row level security;

drop function if exists public.app_list_orders(text, text, text, int);
create function public.app_list_orders(
  p_pin text, p_status text default 'open', p_search text default '', p_limit int default 100)
returns table(
  work_id text, order_no text, store_name text,
  total_lines bigint, reviewed_lines bigint, shortage_lines bigint,
  locked_by_name text, locked_by_me boolean, created_at timestamptz,
  approved_at timestamptz, approved_by_name text)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
begin
  cid := public._checker_id(p_pin);
  if cid is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  return query
  with agg as (
    select l.work_id as wid,
           count(*) as total,
           count(*) filter (
             where coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
                   >= coalesce(l.picked_qty, l.requested_qty)) as reviewed,
           count(*) filter (where l.damage_qty + l.nf_qty > 0) as shortc
    from public.lines l
    group by l.work_id
  )
  select w.work_id, w.order_no, b.store_name,
         a.total, a.reviewed, a.shortc,
         case when w.locked_by is not null
                   and w.lock_seen_at > now() - public._lock_ttl()
              then checker.name end,
         coalesce(w.locked_by = cid
                  and w.lock_seen_at > now() - public._lock_ttl(), false),
         w.created_at, w.qc_approved_at, approver.name
  from public.works w
  join agg a on a.wid = w.work_id
  left join public.branches b on b.order_no = upper(btrim(w.order_no))
  left join public.checkers checker on checker.id = w.locked_by
  left join public.checkers approver on approver.id = w.qc_approved_by
  where (p_status = 'all' or a.reviewed < a.total)
    and (coalesce(p_search, '') = ''
         or w.order_no ilike '%' || p_search || '%'
         or coalesce(b.store_name, '') ilike '%' || p_search || '%')
  order by (a.reviewed >= a.total), w.created_at desc
  limit greatest(1, least(p_limit, 500));
end
$$;
revoke execute on function public.app_list_orders(text, text, text, int)
  from public, anon, authenticated;
grant execute on function public.app_list_orders(text, text, text, int)
  to anon, authenticated;

-- تحقق من الرفع قبل تطبيقه، وسجل أي تغيير في Picked بعد بدء العدّ.
create or replace function public.app_import_export(p_pin text, p_mode text, p_rows jsonb)
returns int
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  aid int;
  r jsonb;
  old_line public.lines%rowtype;
  old_order text;
  approved_at timestamptz;
  requested_imported boolean;
  v_work_id text;
  line_number int;
  item_code text;
  order_number text;
  row_status text;
  row_qty numeric;
  normalized_rows jsonb := '[]'::jsonb;
  new_expected numeric;
  accounted numeric;
  submitted_count bigint;
  stored_count bigint;
  imported_count int;
begin
  aid := public._admin_id(p_pin);
  if aid is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_mode is null or p_mode not in ('requested', 'picked') then
    raise exception 'bad_rows' using errcode = '22023';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'bad_rows' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) = 0 then
    raise exception 'bad_rows' using errcode = '22023';
  end if;
  for r in select value from jsonb_array_elements(p_rows)
  loop
    v_work_id := btrim(coalesce(r->>'work_id', ''));
    order_number := btrim(coalesce(r->>'order_no', ''));
    item_code := btrim(coalesce(r->>'item', ''));
    row_status := lower(btrim(coalesce(r->>'status', '')));
    begin
      line_number := (r->>'line_no')::int;
      row_qty := (r->>'qty')::numeric;
    exception when others then
      raise exception 'bad_rows' using errcode = '22023';
    end;
    if v_work_id = '' or order_number = '' or item_code = ''
       or line_number is null or row_qty is null
       or line_number <= 0 or row_qty <= 0 or row_qty <> trunc(row_qty)
       or (p_mode = 'requested' and row_status <> 'open')
       or (p_mode = 'picked' and row_status = '') then
      raise exception 'bad_rows' using errcode = '22023';
    end if;
    r := jsonb_set(r, '{work_id}', to_jsonb(v_work_id));
    r := jsonb_set(r, '{order_no}', to_jsonb(order_number));
    r := jsonb_set(r, '{item}', to_jsonb(item_code));
    r := jsonb_set(r, '{location}', to_jsonb(btrim(coalesce(r->>'location', ''))));
    r := jsonb_set(r, '{line_no}', to_jsonb(line_number));
    r := jsonb_set(r, '{qty}', to_jsonb(row_qty));
    r := jsonb_set(
      r, '{status}',
      to_jsonb(case when row_status = 'closed' then 'Closed'
                    when row_status = 'open' then 'Open'
                    else btrim(r->>'status') end));
    normalized_rows := normalized_rows || jsonb_build_array(r);

    if exists (select 1 from public.archived_works where work_id = v_work_id) then
      raise exception 'work_archived' using errcode = '22023';
    end if;

    if p_mode = 'requested' then
      perform 1 from public.works where work_id = v_work_id for update;
      select order_no, w.requested_imported
        into old_order, requested_imported
      from public.works w
      where w.work_id = v_work_id;
      if old_order is not null and old_order <> order_number then
        raise exception 'requested_order_mismatch' using errcode = '22023';
      end if;
      select * into old_line from public.lines
      where work_id = v_work_id and line_no = line_number;
      if found and (
        old_line.item is distinct from item_code
        or old_line.location is distinct from btrim(coalesce(r->>'location', ''))
        or old_line.requested_qty is distinct from row_qty
      ) then
        raise exception 'requested_exists' using errcode = '22023';
      end if;
      if coalesce(requested_imported, false) and not found then
        raise exception 'requested_already_imported' using errcode = '22023';
      end if;
    else
      perform 1 from public.works where work_id = v_work_id for update;
      select w.order_no, w.qc_approved_at
        into old_order, approved_at
      from public.works w where w.work_id = v_work_id;
      if old_order is distinct from order_number then
        raise exception 'picked_order_mismatch' using errcode = '22023';
      end if;
      if approved_at is not null then
        raise exception 'order_approved' using errcode = '22023';
      end if;
      select * into old_line from public.lines
      where work_id = v_work_id and line_no = line_number;
      if not found then
        raise exception 'picked_without_requested' using errcode = '22023';
      end if;
      if old_line.item is distinct from item_code then
        raise exception 'picked_item_mismatch' using errcode = '22023';
      end if;
      new_expected := case when row_status = 'closed' then row_qty else old_line.requested_qty end;
      accounted := coalesce(old_line.packed_qty, 0) + old_line.damage_qty + old_line.nf_qty;
      if new_expected < accounted then
        raise exception 'picked_below_count' using errcode = '22023';
      end if;
    end if;
  end loop;

  if exists (
    select 1
    from jsonb_array_elements(normalized_rows) as row_data(value)
    group by value->>'work_id', (value->>'line_no')::int
    having count(*) > 1
  ) then
    raise exception 'duplicate_rows' using errcode = '22023';
  end if;

  if p_mode = 'requested' then
    for v_work_id in
      select distinct value->>'work_id'
      from jsonb_array_elements(normalized_rows) as row_data(value)
    loop
      select w.requested_imported into requested_imported
      from public.works w where w.work_id = v_work_id;
      if coalesce(requested_imported, false) then
        select count(*) into submitted_count
        from jsonb_array_elements(normalized_rows) as row_data(value)
        where value->>'work_id' = v_work_id;
        select count(*) into stored_count
        from public.lines where work_id = v_work_id;
        if submitted_count <> stored_count then
          raise exception 'requested_incomplete' using errcode = '22023';
        end if;
      end if;
    end loop;
  else
    for v_work_id in
      select distinct value->>'work_id'
      from jsonb_array_elements(normalized_rows) as row_data(value)
    loop
      select count(*) into submitted_count
      from jsonb_array_elements(normalized_rows) as row_data(value)
      where value->>'work_id' = v_work_id;
      select count(*) into stored_count
      from public.lines where work_id = v_work_id;
      if submitted_count <> stored_count then
        raise exception 'picked_incomplete' using errcode = '22023';
      end if;
    end loop;

    for r in select value from jsonb_array_elements(normalized_rows)
    loop
      v_work_id := btrim(r->>'work_id');
      line_number := (r->>'line_no')::int;
      row_status := lower(btrim(r->>'status'));
      row_qty := (r->>'qty')::numeric;
      select * into old_line from public.lines
      where work_id = v_work_id and line_no = line_number;
      new_expected := case when row_status = 'closed' then row_qty else old_line.requested_qty end;
      accounted := coalesce(old_line.packed_qty, 0) + old_line.damage_qty + old_line.nf_qty;
      if (new_expected is distinct from coalesce(old_line.picked_qty, old_line.requested_qty)
          or lower(old_line.pick_status) is distinct from row_status)
         and (accounted > 0
              or exists (
                select 1 from public.line_counts
                where work_id = v_work_id and line_no = line_number)
              or exists (
                select 1 from public.line_exceptions
                where work_id = v_work_id and line_no = line_number)) then
        perform public._log_event(
          v_work_id, null, aid, 'picked_target_changed_after_count',
          jsonb_build_object(
            'line_no', line_number,
            'item', old_line.item,
            'old_status', old_line.pick_status,
            'new_status', row_status,
            'old_expected', coalesce(old_line.picked_qty, old_line.requested_qty),
            'new_expected', new_expected));
      end if;
    end loop;
  end if;

  imported_count := public.import_export(p_mode, normalized_rows);
  if p_mode = 'requested' then
    update public.works
       set requested_imported = true
     where work_id in (
       select distinct value->>'work_id'
       from jsonb_array_elements(normalized_rows) as row_data(value));
  end if;
  return imported_count;
end
$$;

revoke execute on function public.app_import_export(text, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.app_import_export(text, text, jsonb)
  to anon, authenticated;

create or replace function public.app_open_order(p_pin text, p_work_id text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  w public.works%rowtype;
  pal public.pallets%rowtype;
  holder text;
  n int;
begin
  cid := public._checker_id(p_pin);
  if cid is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  select * into w from public.works where work_id = p_work_id for update;
  if not found then
    return jsonb_build_object('status', 'no_order');
  end if;
  if w.qc_approved_at is not null then
    return jsonb_build_object('status', 'approved');
  end if;
  if w.locked_by is not null and w.locked_by <> cid
     and w.lock_seen_at > now() - public._lock_ttl() then
    select name into holder from public.checkers where id = w.locked_by;
    return jsonb_build_object('status', 'locked', 'locked_by', holder);
  end if;

  if w.locked_by is not null and w.locked_by <> cid then
    perform public._log_event(
      p_work_id, null, cid, 'lock_taken_over',
      jsonb_build_object('previous', w.locked_by));
  end if;
  update public.works
     set locked_by = cid,
         locked_at = case when locked_by is distinct from cid then now() else locked_at end,
         lock_seen_at = now()
   where work_id = p_work_id;
  perform public._log_event(p_work_id, null, cid, 'open');

  select * into pal
  from public.pallets
  where work_id = p_work_id and status = 'open'
  order by seq desc
  limit 1;
  if not found then
    update public.works set pallet_seq = pallet_seq + 1
     where work_id = p_work_id
     returning pallet_seq into n;
    insert into public.pallets(pallet_no, work_id, seq, created_by)
    values (w.order_no || '-' || lpad(n::text, 5, '0'), p_work_id, n, cid)
    returning * into pal;
    perform public._log_event(p_work_id, pal.pallet_no, cid, 'pallet_created');
  end if;
  return jsonb_build_object('status', 'ok', 'pallet_no', pal.pallet_no);
end
$$;

create or replace function public.app_approve_order(p_pin text, p_work_id text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  aid int;
  w public.works%rowtype;
  item_count bigint;
begin
  aid := public._admin_id(p_pin);
  if aid is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into w from public.works where work_id = p_work_id for update;
  if not found then
    return jsonb_build_object('status', 'no_order');
  end if;
  if w.qc_approved_at is not null then
    return jsonb_build_object('status', 'already_approved');
  end if;
  if w.locked_by is not null and w.locked_by <> aid
     and w.lock_seen_at > now() - public._lock_ttl() then
    return jsonb_build_object('status', 'locked');
  end if;
  if not exists (select 1 from public.lines where work_id = p_work_id)
     or exists (
       select 1 from public.lines l
       where l.work_id = p_work_id
         and coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
             < coalesce(l.picked_qty, l.requested_qty)) then
    return jsonb_build_object('status', 'incomplete');
  end if;

  select count(*) into item_count
  from public.lines where work_id = p_work_id;
  update public.pallets
     set status = 'closed', closed_by = aid, closed_at = now()
   where work_id = p_work_id and status = 'open';
  update public.works
     set qc_approved_by = aid,
         qc_approved_at = now(),
         locked_by = null,
         locked_at = null,
         lock_seen_at = null
   where work_id = p_work_id;
  perform public._log_event(
    p_work_id, null, aid, 'order_approved',
    jsonb_build_object('line_count', item_count, 'previous_lock', w.locked_by));
  return jsonb_build_object('status', 'ok');
end
$$;
revoke execute on function public.app_approve_order(text, text)
  from public, anon, authenticated;
grant execute on function public.app_approve_order(text, text)
  to anon, authenticated;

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

revoke execute on function public.app_confirm_item_count(text, text, text, numeric, numeric, numeric, timestamptz)
  from public, anon, authenticated;
grant execute on function public.app_confirm_item_count(text, text, text, numeric, numeric, numeric, timestamptz)
  to anon, authenticated;

-- حذف ذري بعد الأرشفة: يمنع تغيّر الطلب بين آخر تحقق والحذف.
create or replace function public.archive_delete_work(
  p_work_id text,
  p_line_snapshot jsonb,
  p_count_rows bigint,
  p_exception_rows bigint,
  p_event_rows bigint,
  p_pallet_rows bigint)
returns boolean
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  w public.works%rowtype;
  current_snapshot jsonb;
  current_count bigint;
  current_exceptions bigint;
  current_events bigint;
  current_pallets bigint;
begin
  select * into w from public.works where work_id = p_work_id for update;
  if not found then
    return false;
  end if;
  if w.qc_approved_at is null then
    return false;
  end if;
  if exists (select 1 from public.archived_works where work_id = p_work_id) then
    return false;
  end if;
  if w.locked_by is not null
     and (w.lock_seen_at is null or w.lock_seen_at > now() - public._lock_ttl()) then
    return false;
  end if;
  if not exists (select 1 from public.lines where work_id = p_work_id)
     or exists (
       select 1 from public.lines l
       where l.work_id = p_work_id
         and coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
             < coalesce(l.picked_qty, l.requested_qty)) then
    return false;
  end if;

  select coalesce(
           jsonb_agg(jsonb_build_object(
             'line_no', l.line_no,
             'item', l.item,
             'location', l.location,
             'requested_qty', l.requested_qty,
             'pick_status', l.pick_status,
             'picked_qty', l.picked_qty,
             'packed_qty', l.packed_qty,
             'packed_by', l.packed_by,
             'damage_qty', l.damage_qty,
             'nf_qty', l.nf_qty)
             order by l.line_no),
           '[]'::jsonb)
    into current_snapshot
  from public.lines l
  where l.work_id = p_work_id;

  select count(*) into current_count
  from public.line_counts where work_id = p_work_id;
  select count(*) into current_exceptions
  from public.line_exceptions where work_id = p_work_id;
  select count(*) into current_events
  from public.order_events where work_id = p_work_id;
  select count(*) into current_pallets
  from public.pallets where work_id = p_work_id;

  if current_snapshot is distinct from p_line_snapshot
     or current_count <> p_count_rows
     or current_exceptions <> p_exception_rows
     or current_events <> p_event_rows
     or current_pallets <> p_pallet_rows then
    return false;
  end if;

  insert into public.archived_works(work_id, order_no)
  values (p_work_id, w.order_no);
  delete from public.order_events where work_id = p_work_id;
  delete from public.works where work_id = p_work_id;
  return true;
end
$$;

revoke execute on function public.archive_delete_work(text, jsonb, bigint, bigint, bigint, bigint)
  from public, anon, authenticated;
grant execute on function public.archive_delete_work(text, jsonb, bigint, bigint, bigint, bigint)
  to service_role;

-- السماح بتغيير البالتة بعد تسجيل NOT FOUND أو DAMAGE حتى لو لم يوجد عدّ موجب.
create or replace function public.app_new_pallet(p_pin text, p_work_id text)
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
  cid := public._checker_id(p_pin);
  if cid is null then
    raise exception 'invalid pin' using errcode = '28000';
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

  select * into pal
  from public.pallets
  where work_id = p_work_id and status = 'open'
  order by seq desc
  limit 1;
  if found then
    if not exists (
      select 1 from public.line_counts where pallet_no = pal.pallet_no
      union all
      select 1 from public.line_exceptions where pallet_no = pal.pallet_no
    ) then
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
