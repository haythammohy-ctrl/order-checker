-- النسخة 3: شاشة "البيانات" للأدمن: رفع الشيتات من التطبيق، تصدير نسخة، وحالة قاعدة البيانات.
-- شغّله مرة واحدة في Supabase > SQL Editor (بعد migration_v2.sql). آمن لو اتشغّل أكتر من مرة.
-- كل الدوال بتتحقق من PIN الأدمن، فمفيش أي مفتاح سري جوه التطبيق.

-- ===== رفع Requested / Picked =====
create or replace function public.app_import_export(p_pin text, p_mode text, p_rows jsonb)
returns int language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._admin_id(p_pin) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rows) <> 'array' then
    raise exception 'bad_rows' using errcode = '22023';
  end if;
  return public.import_export(p_mode, p_rows);
end $$;

-- ===== رفع الفروع =====
create or replace function public.app_import_branches(p_pin text, p_rows jsonb)
returns int language plpgsql security definer set search_path = public, extensions as $$
declare r jsonb; n int := 0;
begin
  if public._admin_id(p_pin) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  for r in select * from jsonb_array_elements(p_rows) loop
    if coalesce(btrim(r->>'order_no'), '') = '' then continue; end if;
    insert into public.branches(order_no, store_name)
    values (upper(btrim(r->>'order_no')), btrim(coalesce(r->>'store_name', '')))
    on conflict (order_no) do update set store_name = excluded.store_name, updated_at = now();
    n := n + 1;
  end loop;
  return n;
end $$;

-- ===== حالة قاعدة البيانات =====
create or replace function public.app_db_status(p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare la text;
begin
  if public._admin_id(p_pin) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select value into la from public.app_settings where key = 'last_archive';
  return jsonb_build_object(
    'db_bytes',    pg_database_size(current_database()),
    'limit_bytes', 500 * 1024 * 1024,
    'orders',      (select count(*) from public.works),
    'lines',       (select count(*) from public.lines),
    'branches',    (select count(*) from public.branches),
    'oldest_order', (select min(created_at) from public.works),
    'last_archive', case when la is null then null else la::jsonb end
  );
end $$;

-- ===== تصدير: تقرير السطور =====
create or replace function public.app_export_lines(
  p_pin text, p_days int default null, p_offset int default 0, p_limit int default 1000)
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
  where p_days is null or w.created_at >= now() - make_interval(days => p_days)
  order by w.created_at, l.work_id, l.line_no
  offset greatest(p_offset, 0) limit least(greatest(p_limit, 1), 1000);
end $$;

-- ===== تصدير: سجل كل خطوة بالوقت (عدّ، NOT FOUND/DAMAGE، أحداث) =====
create or replace function public.app_export_log(
  p_pin text, p_days int default null, p_offset int default 0, p_limit int default 1000)
returns table(
  at timestamptz, order_no text, store_name text, pallet_no text, line_no int, item text,
  kind text, qty numeric, by_name text, detail text)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._admin_id(p_pin) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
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
  select ev.at, w.order_no, b.store_name, ev.pno, ev.lno, l.item, ev.kind, ev.q, c.name, ev.dt
  from ev
  join public.works w on w.work_id = ev.wid
  left join public.branches b on b.order_no = upper(btrim(w.order_no))
  left join public.lines l on l.work_id = ev.wid and l.line_no = ev.lno
  left join public.checkers c on c.id = ev.cid
  where p_days is null or w.created_at >= now() - make_interval(days => p_days)
  order by ev.at, ev.ord, ev.id
  offset greatest(p_offset, 0) limit least(greatest(p_limit, 1), 1000);
end $$;

revoke execute on function public.app_import_export(text, text, jsonb)     from public, anon, authenticated;
revoke execute on function public.app_import_branches(text, jsonb)          from public, anon, authenticated;
revoke execute on function public.app_db_status(text)                       from public, anon, authenticated;
revoke execute on function public.app_export_lines(text, int, int, int)     from public, anon, authenticated;
revoke execute on function public.app_export_log(text, int, int, int)       from public, anon, authenticated;
grant  execute on function public.app_import_export(text, text, jsonb)     to anon, authenticated;
grant  execute on function public.app_import_branches(text, jsonb)          to anon, authenticated;
grant  execute on function public.app_db_status(text)                       to anon, authenticated;
grant  execute on function public.app_export_lines(text, int, int, int)     to anon, authenticated;
grant  execute on function public.app_export_log(text, int, int, int)       to anon, authenticated;
