-- Hotfix 4.5: device-scoped login throttling, blind-count privacy,
-- catalog barcode ownership, atomic PIN changes, and guarded archive deletion.
-- Run once after migration_v10_batch4.sql. Safe to re-run; archive deletion
-- only occurs when archive_to_sqlserver.py explicitly calls its RPC.

-- A bcrypt hash is salted per user and cannot have a useful UNIQUE index.
-- Serialize all app-level PIN creation/reset operations on the candidate PIN.
create or replace function public._lock_pin_candidate(p_new_pin text)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('pin:' || p_new_pin, 0));
end
$$;
revoke all on function public._lock_pin_candidate(text) from public, anon, authenticated;

-- The request's device id is random, stable per app install, and never an auth secret.
create index if not exists login_attempts_attempted_at_idx
  on public.login_attempts(attempted_at);
drop function if exists public.app_login(text);
drop function if exists public.app_login(text, text);
create function public.app_login(p_pin text, p_device_id text)
returns table(id int, name text, role text, token text)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  ckey text;
  device_key text;
  fail_count int;
  cleanup_locked boolean;
  u record;
  raw_token text;
begin
  if p_device_id is null or p_device_id !~ '^[0-9a-fA-F]{32,128}$' then
    raise exception 'invalid device' using errcode = '22023';
  end if;
  device_key := encode(extensions.digest(lower(p_device_id), 'sha256'), 'hex');
  ckey := public._login_client_key() || ':' || device_key;
  perform pg_advisory_xact_lock(hashtextextended('login:' || ckey, 0));
  cleanup_locked := pg_try_advisory_xact_lock(
    hashtextextended('login-attempt-cleanup', 0));
  if cleanup_locked then
    with expired as (
      select la.id from public.login_attempts as la
       where attempted_at < now() - interval '15 minutes'
       order by attempted_at
       limit 500
    )
    delete from public.login_attempts a using expired e where a.id = e.id;
  end if;

  delete from public.login_attempts
   where client_key = ckey
     and attempted_at < now() - interval '15 minutes';
  select count(*)::int into fail_count
    from public.login_attempts
   where client_key = ckey
     and attempted_at >= now() - interval '15 minutes';
  if fail_count >= 5 then
    raise exception 'too_many_attempts' using errcode = 'P0001';
  end if;

  select c.id, c.name, c.role into u
    from public.checkers c
   where c.active and c.pin_hash = extensions.crypt(p_pin, c.pin_hash)
   limit 1;
  if not found then
    insert into public.login_attempts(client_key) values (ckey);
    return;
  end if;

  delete from public.login_attempts where client_key = ckey;
  delete from public.user_sessions where expires_at <= now();
  raw_token := encode(extensions.gen_random_bytes(32), 'hex');
  insert into public.user_sessions(user_id, token_hash, expires_at)
  values (
    u.id,
    encode(extensions.digest(raw_token, 'sha256'), 'hex'),
    now() + interval '12 hours'
  );
  return query select u.id, u.name, u.role, raw_token;
end
$$;
revoke execute on function public.app_login(text, text) from public, anon, authenticated;
grant execute on function public.app_login(text, text) to anon, authenticated;

-- Keep PIN uniqueness checks and writes in one serialized transaction.
create or replace function public.app_create_user(
  p_token text, p_name text, p_new_pin text, p_role text default 'checker')
returns int
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  new_id int;
begin
  if public._session_admin_id(p_token) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if coalesce(btrim(p_name), '') = '' then
    raise exception 'name_required' using errcode = '22023';
  end if;
  if p_new_pin !~ '^[0-9]{4,8}$' then
    raise exception 'pin_format' using errcode = '22023';
  end if;
  if p_role not in ('admin', 'checker') then
    raise exception 'role_invalid' using errcode = '22023';
  end if;
  perform public._lock_pin_candidate(p_new_pin);
  if public._pin_in_use(p_new_pin) then
    raise exception 'pin_taken' using errcode = '23505';
  end if;
  insert into public.checkers(name, pin_hash, role)
  values (btrim(p_name), extensions.crypt(p_new_pin, extensions.gen_salt('bf')), p_role)
  returning id into new_id;
  return new_id;
end
$$;

create or replace function public.app_reset_user_pin(
  p_token text, p_user_id int, p_new_pin text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if public._session_admin_id(p_token) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_new_pin !~ '^[0-9]{4,8}$' then
    raise exception 'pin_format' using errcode = '22023';
  end if;
  perform public._lock_pin_candidate(p_new_pin);
  if public._pin_in_use(p_new_pin) then
    raise exception 'pin_taken' using errcode = '23505';
  end if;
  update public.checkers
     set pin_hash = extensions.crypt(p_new_pin, extensions.gen_salt('bf'))
   where id = p_user_id;
  delete from public.user_sessions where user_id = p_user_id;
end
$$;

-- Return expected quantities only to admins, at the database boundary.
create or replace function public.app_pallet_detail(p_token text, p_work_id text)
returns table(
  pallet_no text, seq int, pallet_status text,
  line_no int, item text, description text, barcode text,
  requested_qty numeric, picked_qty numeric, reviewed_qty numeric,
  shortage_qty numeric, damage_qty numeric, not_found_qty numeric)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  is_admin boolean;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  is_admin := public._session_admin_id(p_token) is not null;
  return query
  with counts as (
    select c.pallet_no, c.line_no, sum(c.qty) as counted_qty
    from public.line_counts c
    where c.work_id = p_work_id
    group by c.pallet_no, c.line_no
  ), exceptions as (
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
         case when is_admin then l.requested_qty end,
         case when is_admin then coalesce(l.picked_qty, l.requested_qty) end,
         coalesce(c.counted_qty, 0) + coalesce(e.damage, 0)
           + case when l.nf_qty > 0 then least(coalesce(e.nf, 0), l.nf_qty) else 0 end,
         case when is_admin then greatest(coalesce(l.picked_qty, l.requested_qty)
           - coalesce(l.packed_qty, 0) - l.damage_qty - l.nf_qty, 0) end,
         coalesce(e.damage, 0),
         case when l.nf_qty > 0 then least(coalesce(e.nf, 0), l.nf_qty) else 0 end
  from public.pallets p
  join public.lines l on l.work_id = p.work_id
  left join public.items i on i.item = l.item
  left join counts c on c.pallet_no = p.pallet_no and c.line_no = l.line_no
  left join exceptions e on e.pallet_no = p.pallet_no and e.line_no = l.line_no
  where p.work_id = p_work_id
    and (coalesce(c.counted_qty, 0) > 0 or coalesce(e.damage, 0) > 0
         or (l.nf_qty > 0 and coalesce(e.nf, 0) > 0))
  order by p.seq, l.line_no;
end
$$;

create or replace function public.app_order_report(p_token text, p_work_id text)
returns table(
  line_no int, item text, description text, barcode text,
  requested_qty numeric, picked_qty numeric, packed_qty numeric,
  damage_qty numeric, not_found_qty numeric, shortage_qty numeric,
  reviewed_qty numeric, status text)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  is_admin boolean;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  is_admin := public._session_admin_id(p_token) is not null;
  return query
  select l.line_no, l.item, coalesce(i.description, ''),
         coalesce((select min(b.raw) from public.item_barcodes b where b.item = l.item), ''),
         case when is_admin then l.requested_qty end,
         case when is_admin then coalesce(l.picked_qty, l.requested_qty) end,
         coalesce(l.packed_qty, 0), l.damage_qty, l.nf_qty,
         case when is_admin then greatest(coalesce(l.picked_qty, l.requested_qty)
           - coalesce(l.packed_qty, 0) - l.damage_qty - l.nf_qty, 0) end,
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

-- Database preflight for catalog imports. Only actual ownership conflicts are returned.
create or replace function public.app_check_barcode_conflicts(
  p_token text, p_rows jsonb)
returns table(barcode text, existing_item text, incoming_item text)
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if public._session_admin_id(p_token) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'bad_items' using errcode = '22023';
  end if;
  return query
  with incoming as (
    select distinct value->>'barcode' as barcode, value->>'item' as item
    from jsonb_array_elements(p_rows)
    where coalesce(value->>'barcode', '') <> ''
  )
  select incoming.barcode, b.item, incoming.item
  from incoming
  join public.item_barcodes b on b.barcode = incoming.barcode
  where b.item is distinct from incoming.item
  order by incoming.barcode;
end
$$;

-- Shared implementation validates the exact old->new ownership approval under the upsert lock.
create or replace function public._app_import_items(
  p_token text, p_rows jsonb, p_approved_conflicts jsonb)
returns int
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  r jsonb;
  item_code text;
  image_link text;
  barcode_code text;
  raw_code text;
  n int := 0;
  changed int;
begin
  if public._session_admin_id(p_token) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array'
     or jsonb_typeof(p_approved_conflicts) is distinct from 'array' then
    raise exception 'bad_items' using errcode = '22023';
  end if;
  for r in select value from jsonb_array_elements(p_rows)
  loop
    item_code := btrim(coalesce(r->>'item', ''));
    image_link := btrim(coalesce(r->>'image_url', ''));
    barcode_code := btrim(coalesce(r->>'barcode', ''));
    raw_code := coalesce(r->>'raw', barcode_code);
    if item_code = '' or (image_link <> '' and image_link !~ '^https://[^[:space:]]+$') then
      raise exception 'bad_items' using errcode = '22023';
    end if;

    insert into public.items(item, description, image_url)
    values (item_code, btrim(coalesce(r->>'description', '')), image_link)
    on conflict (item) do update
      set description = excluded.description,
          image_url = case when excluded.image_url <> '' then excluded.image_url
                           else public.items.image_url end;

    if barcode_code <> '' then
      insert into public.item_barcodes(barcode, raw, item)
      values (barcode_code, raw_code, item_code)
      on conflict (barcode) do update
        set raw = excluded.raw, item = excluded.item
      where public.item_barcodes.item = excluded.item
         or exists (
           select 1
           from jsonb_array_elements(p_approved_conflicts) approved(value)
           where approved.value->>'barcode' = excluded.barcode
             and approved.value->>'existing_item' = public.item_barcodes.item
             and approved.value->>'incoming_item' = excluded.item
         );
      get diagnostics changed = row_count;
      if changed = 0 then
        raise exception 'barcode_conflict' using errcode = '23505';
      end if;
    end if;
    n := n + 1;
  end loop;
  return n;
end
$$;
revoke all on function public._app_import_items(text, jsonb, jsonb) from public, anon, authenticated;

create or replace function public.app_import_items(p_token text, p_rows jsonb)
returns int
language sql
security definer
set search_path = public, extensions
as $$
  select public._app_import_items(p_token, p_rows, '[]'::jsonb);
$$;

create or replace function public.app_import_items_approved(
  p_token text, p_rows jsonb, p_approved_conflicts jsonb)
returns int
language sql
security definer
set search_path = public, extensions
as $$
  select public._app_import_items(p_token, p_rows, p_approved_conflicts);
$$;

revoke execute on function public.app_check_barcode_conflicts(text, jsonb) from public, anon, authenticated;
revoke execute on function public.app_import_items(text, jsonb) from public, anon, authenticated;
revoke execute on function public.app_import_items_approved(text, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.app_check_barcode_conflicts(text, jsonb) to anon, authenticated;
grant execute on function public.app_import_items(text, jsonb) to anon, authenticated;
grant execute on function public.app_import_items_approved(text, jsonb, jsonb) to anon, authenticated;

-- Atomic archive hand-off. The archive script commits SQL Server first, then calls this
-- function; any validation failure returns false and leaves every Supabase row intact.
create or replace function public.archive_delete_work(
  p_work_id text,
  p_line_snapshot jsonb,
  p_count_rows int,
  p_exception_rows int,
  p_event_rows int,
  p_pallet_rows int)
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
begin
  if coalesce(btrim(p_work_id), '') = ''
     or jsonb_typeof(p_line_snapshot) is distinct from 'array'
     or p_count_rows < 0 or p_exception_rows < 0
     or p_event_rows < 0 or p_pallet_rows < 0 then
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
  if actual_counts <> p_count_rows or actual_exceptions <> p_exception_rows
     or actual_events <> p_event_rows or actual_pallets <> p_pallet_rows then
    return false;
  end if;

  insert into public.archived_works(work_id, order_no)
  values (p_work_id, w.order_no);

  delete from public.order_events where work_id = p_work_id;
  delete from public.line_exceptions where work_id = p_work_id;
  delete from public.line_counts where work_id = p_work_id;
  delete from public.pallets where work_id = p_work_id;
  delete from public.lines where work_id = p_work_id;
  delete from public.works where work_id = p_work_id;
  return true;
end
$$;
revoke all on function public.archive_delete_work(text, jsonb, int, int, int, int)
  from public, anon, authenticated;
grant execute on function public.archive_delete_work(text, jsonb, int, int, int, int)
  to service_role;

notify pgrst, 'reload schema';
