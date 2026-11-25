-- Batch 3 migration: Security (Rate Limiting + Session Tokens) & 100-User Performance
-- Run once in Supabase SQL Editor after previous migrations (idempotent).

create extension if not exists pgcrypto with schema extensions;

-- ===== 1. Missing Indexes =====
create index if not exists line_counts_pallet_idx
  on public.line_counts(pallet_no);

create index if not exists line_exceptions_pallet_idx
  on public.line_exceptions(pallet_no);

create index if not exists pallets_work_status_idx
  on public.pallets(work_id, status);

create index if not exists works_created_at_idx
  on public.works(created_at desc);

create index if not exists works_order_no_norm_idx
  on public.works(upper(btrim(order_no)));

-- ===== 2. Cached Order Line Counters on works (eliminates full lines scan in app_list_orders) =====
alter table public.works
  add column if not exists total_lines    int not null default 0,
  add column if not exists reviewed_lines int not null default 0,
  add column if not exists shortage_lines int not null default 0;

update public.works w
   set total_lines    = coalesce(a.total, 0),
       reviewed_lines = coalesce(a.reviewed, 0),
       shortage_lines = coalesce(a.shortc, 0)
  from (
    select l.work_id as wid,
           count(*)::int as total,
           count(*) filter (
             where coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
                   >= coalesce(l.picked_qty, l.requested_qty)
           )::int as reviewed,
           count(*) filter (where l.damage_qty + l.nf_qty > 0)::int as shortc
      from public.lines l
     group by l.work_id
  ) a
 where w.work_id = a.wid;

create index if not exists works_open_created_idx
  on public.works(created_at desc)
  where total_lines > 0 and reviewed_lines < total_lines;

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
      select count(*)::int as total,
             count(*) filter (
               where coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
                     >= coalesce(l.picked_qty, l.requested_qty)
             )::int as reviewed,
             count(*) filter (where l.damage_qty + l.nf_qty > 0)::int as shortc
        from public.lines l
       where l.work_id = p_work_id
    ) a
   where w.work_id = p_work_id;
$$;
revoke all on function public._refresh_work_counts(text) from public, anon, authenticated;

-- ===== 3. Login Rate Limiting (login_attempts) =====
create table if not exists public.login_attempts (
  id           bigserial primary key,
  client_key   text not null,
  attempted_at timestamptz not null default now()
);
create index if not exists login_attempts_key_time_idx
  on public.login_attempts(client_key, attempted_at desc);
create index if not exists login_attempts_attempted_at_idx
  on public.login_attempts(attempted_at);
alter table public.login_attempts enable row level security;

create or replace function public._login_client_key()
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  hdrs jsonb;
  xff text;
begin
  begin
    hdrs := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    hdrs := null;
  end;
  xff := btrim(split_part(coalesce(hdrs->>'x-forwarded-for', ''), ',', 1));
  return coalesce(nullif(xff, ''), 'global');
end
$$;
revoke all on function public._login_client_key() from public, anon, authenticated;

-- ===== 4. Session Tokens (user_sessions: SHA-256 hashed, indexed, 12-hour TTL) =====
create table if not exists public.user_sessions (
  id         bigserial primary key,
  user_id    int not null references public.checkers(id) on delete cascade,
  token_hash text not null unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '12 hours')
);
create index if not exists user_sessions_user_idx on public.user_sessions(user_id);
create index if not exists user_sessions_expires_idx on public.user_sessions(expires_at);
alter table public.user_sessions enable row level security;

create or replace function public._session_checker_id(p_token text)
returns int
language sql
stable
security definer
set search_path = public, extensions
as $$
  select s.user_id
    from public.user_sessions s
    join public.checkers c on c.id = s.user_id
   where p_token is not null
     and length(p_token) >= 16
     and s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now()
     and c.active = true
   limit 1;
$$;

create or replace function public._session_admin_id(p_token text)
returns int
language sql
stable
security definer
set search_path = public, extensions
as $$
  select s.user_id
    from public.user_sessions s
    join public.checkers c on c.id = s.user_id
   where p_token is not null
     and length(p_token) >= 16
     and s.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now()
     and c.active = true
     and c.role = 'admin'
   limit 1;
$$;

revoke all on function public._session_checker_id(text) from public, anon, authenticated;
revoke all on function public._session_admin_id(text)   from public, anon, authenticated;

-- ===== 5. app_login (with Rate Limit + Session Token) & app_logout =====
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
      select id from public.login_attempts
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

create or replace function public.app_logout(p_token text)
returns void
language sql
security definer
set search_path = public, extensions
as $$
  delete from public.user_sessions
   where p_token is not null
     and token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
$$;

revoke execute on function public.app_login(text, text) from public, anon, authenticated;
revoke execute on function public.app_logout(text) from public, anon, authenticated;
grant  execute on function public.app_login(text, text) to anon, authenticated;
grant  execute on function public.app_logout(text) to anon, authenticated;

-- ===== 6. Optimized app_list_orders (Session Token, zero full scan on lines) =====
drop function if exists public.app_list_orders(text, text, text, int);
create function public.app_list_orders(
  p_token text, p_status text default 'open', p_search text default '', p_limit int default 100)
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
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  return query
  select w.work_id, w.order_no, b.store_name,
         w.total_lines::bigint, w.reviewed_lines::bigint, w.shortage_lines::bigint,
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
  order by (w.reviewed_lines >= w.total_lines), w.created_at desc
  limit greatest(1, least(p_limit, 500));
end
$$;
revoke execute on function public.app_list_orders(text, text, text, int) from public, anon, authenticated;
grant  execute on function public.app_list_orders(text, text, text, int) to anon, authenticated;

-- ===== 7. Order & Pallet RPCs converted to p_token =====
drop function if exists public.app_open_order(text, text);
create function public.app_open_order(p_token text, p_work_id text)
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

drop function if exists public.app_heartbeat(text, text);
create function public.app_heartbeat(p_token text, p_work_id text)
returns boolean
language plpgsql
security definer
set search_path = public, extensions
as $$
declare cid int; hit int;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then raise exception 'invalid session' using errcode = '28000'; end if;
  update public.works set lock_seen_at = now()
   where work_id = p_work_id and locked_by = cid;
  get diagnostics hit = row_count;
  return hit > 0;
end $$;

drop function if exists public.app_release_order(text, text);
create function public.app_release_order(p_token text, p_work_id text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare cid int; hit int;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then raise exception 'invalid session' using errcode = '28000'; end if;
  update public.works set locked_by = null where work_id = p_work_id and locked_by = cid;
  get diagnostics hit = row_count;
  if hit > 0 then perform public._log_event(p_work_id, null, cid, 'release'); end if;
end $$;

drop function if exists public.app_force_unlock(text, text);
create function public.app_force_unlock(p_token text, p_work_id text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare aid int;
begin
  aid := public._session_admin_id(p_token);
  if aid is null then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.works set locked_by = null where work_id = p_work_id;
  perform public._log_event(p_work_id, null, aid, 'force_unlock');
end $$;

drop function if exists public.app_approve_order(text, text);
create function public.app_approve_order(p_token text, p_work_id text)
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
  aid := public._session_admin_id(p_token);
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

drop function if exists public.app_new_pallet(text, text);
create function public.app_new_pallet(p_token text, p_work_id text)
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

drop function if exists public.app_get_order_lines(text, text);
create function public.app_get_order_lines(p_token text, p_work_id text)
returns table(
  line_no int, item text, description text, image_url text, barcodes text[],
  counted numeric, damage numeric, not_found numeric,
  reviewed boolean, has_pick boolean)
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
           l.picked_qty is not null
    from public.lines l
    left join public.items i on i.item = l.item
    where l.work_id = p_work_id
    order by l.line_no;
end
$$;

drop function if exists public.app_confirm_item_count(text, text, text, numeric, numeric, numeric, timestamptz);
create function public.app_confirm_item_count(
  p_token text,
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
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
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

  return jsonb_build_object(
    'status', 'ok',
    'pallet_no', pal.pallet_no,
    'cleared_nf', clear_total);
end
$$;

drop function if exists public.app_pallet_summary(text, text);
create function public.app_pallet_summary(p_token text, p_work_id text)
returns table(pallet_no text, seq int, status text, units numeric, line_count bigint,
              created_at timestamptz, closed_at timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._session_checker_id(p_token) is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  return query
    select p.pallet_no, p.seq, p.status, coalesce(sum(c.qty), 0), count(distinct c.line_no),
           p.created_at, p.closed_at
    from public.pallets p
    left join public.line_counts c on c.pallet_no = p.pallet_no
    where p.work_id = p_work_id
    group by p.pallet_no, p.seq, p.status, p.created_at, p.closed_at
    order by p.seq;
end $$;

drop function if exists public.app_pallet_detail(text, text);
create function public.app_pallet_detail(p_token text, p_work_id text)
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
         case when is_admin then l.requested_qty end,
         case when is_admin then coalesce(l.picked_qty, l.requested_qty) end,
         coalesce(c.counted_qty, 0)
           + coalesce(e.damage, 0)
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
    and (coalesce(c.counted_qty, 0) > 0
         or coalesce(e.damage, 0) > 0
         or (l.nf_qty > 0 and coalesce(e.nf, 0) > 0))
  order by p.seq, l.line_no;
end
$$;

drop function if exists public.app_order_report(text, text);
create function public.app_order_report(p_token text, p_work_id text)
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

-- ===== 8. User Management RPCs converted to p_token =====
drop function if exists public.app_list_users(text);
create function public.app_list_users(p_token text)
returns table(id int, name text, role text, active boolean)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._session_admin_id(p_token) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query select c.id, c.name, c.role, c.active from public.checkers c order by c.id;
end $$;

drop function if exists public.app_create_user(text, text, text, text);
create function public.app_create_user(
  p_token text, p_name text, p_new_pin text, p_role text default 'checker')
returns int language plpgsql security definer set search_path = public, extensions as $$
declare new_id int;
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
  perform pg_advisory_xact_lock(hashtextextended('pin:' || p_new_pin, 0));
  if public._pin_in_use(p_new_pin) then
    raise exception 'pin_taken' using errcode = '23505';
  end if;
  insert into public.checkers(name, pin_hash, role)
  values (btrim(p_name), extensions.crypt(p_new_pin, extensions.gen_salt('bf')), p_role)
  returning id into new_id;
  return new_id;
end $$;

drop function if exists public.app_set_user_active(text, int, boolean);
create function public.app_set_user_active(p_token text, p_user_id int, p_active boolean)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare me int;
begin
  me := public._session_admin_id(p_token);
  if me is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if me = p_user_id and not p_active then
    raise exception 'self_deactivate' using errcode = '22023';
  end if;
  update public.checkers set active = p_active where id = p_user_id;
  if not p_active then
    delete from public.user_sessions where user_id = p_user_id;
  end if;
end $$;

drop function if exists public.app_reset_user_pin(text, int, text);
create function public.app_reset_user_pin(p_token text, p_user_id int, p_new_pin text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._session_admin_id(p_token) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_new_pin !~ '^[0-9]{4,8}$' then
    raise exception 'pin_format' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('pin:' || p_new_pin, 0));
  if public._pin_in_use(p_new_pin) then
    raise exception 'pin_taken' using errcode = '23505';
  end if;
  update public.checkers
     set pin_hash = extensions.crypt(p_new_pin, extensions.gen_salt('bf'))
   where id = p_user_id;
  delete from public.user_sessions where user_id = p_user_id;
end $$;

drop function if exists public.app_update_user(text, int, text, text);
create function public.app_update_user(
  p_token text, p_user_id int, p_name text, p_role text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  me int;
begin
  me := public._session_admin_id(p_token);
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

drop function if exists public.app_delete_user(text, int);
create function public.app_delete_user(p_token text, p_user_id int)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  me int;
  active_admins int;
begin
  me := public._session_admin_id(p_token);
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
  delete from public.user_sessions where user_id = p_user_id;
end
$$;

-- ===== 9. Data, Import & Export RPCs converted to p_token + O(N) app_import_export =====
drop function if exists public.app_import_export(text, text, jsonb);
create function public.app_import_export(p_token text, p_mode text, p_rows jsonb)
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
  normalized_rows jsonb;
  new_expected numeric;
  accounted numeric;
  submitted_count bigint;
  stored_count bigint;
  imported_count int;
begin
  aid := public._session_admin_id(p_token);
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

  -- Validate every row in O(N) without O(N^2) jsonb array concatenation.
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

  -- Build normalized jsonb array in a single O(N) pass via jsonb_agg.
  select jsonb_agg(
    jsonb_build_object(
      'work_id',  btrim(r->>'work_id'),
      'order_no', btrim(r->>'order_no'),
      'line_no',  (r->>'line_no')::int,
      'item',     btrim(r->>'item'),
      'location', btrim(coalesce(r->>'location', '')),
      'qty',      (r->>'qty')::numeric,
      'status',   case lower(btrim(r->>'status'))
                    when 'closed' then 'Closed'
                    when 'open'   then 'Open'
                    else btrim(r->>'status')
                  end
    )
  )
  into normalized_rows
  from jsonb_array_elements(p_rows) as t(r);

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
      v_work_id := r->>'work_id';
      line_number := (r->>'line_no')::int;
      row_status := lower(r->>'status');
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

  for v_work_id in
    select distinct value->>'work_id'
    from jsonb_array_elements(normalized_rows) as row_data(value)
  loop
    perform public._refresh_work_counts(v_work_id);
  end loop;

  return imported_count;
end
$$;

drop function if exists public.app_import_branches(text, jsonb);
create function public.app_import_branches(p_token text, p_rows jsonb)
returns int language plpgsql security definer set search_path = public, extensions as $$
declare r jsonb; n int := 0;
begin
  if public._session_admin_id(p_token) is null then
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

drop function if exists public.app_import_items(text, jsonb);
create function public.app_import_items(p_token text, p_rows jsonb)
returns int
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  r jsonb;
  item_code text;
  image_link text;
  current_item text;
  barcode_changed int;
  n int := 0;
begin
  if public._session_admin_id(p_token) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'bad_items' using errcode = '22023';
  end if;
  for r in select value from jsonb_array_elements(p_rows)
  loop
    item_code := btrim(coalesce(r->>'item', ''));
    image_link := btrim(coalesce(r->>'image_url', ''));
    if item_code = '' or (image_link <> ''
       and image_link !~ '^https://[^[:space:]]+$') then
      raise exception 'bad_items' using errcode = '22023';
    end if;

    insert into public.items(item, description, image_url)
    values (
      item_code,
      btrim(coalesce(r->>'description', '')),
      image_link
    )
    on conflict (item) do update
      set description = excluded.description,
          image_url = case
            when excluded.image_url <> '' then excluded.image_url
            else public.items.image_url
          end;

    if coalesce(r->>'barcode', '') <> '' then
      select b.item into current_item
      from public.item_barcodes b
      where b.barcode = r->>'barcode'
      for update;
      if current_item is not null and current_item <> item_code then
        raise exception 'barcode_conflict' using errcode = '23505';
      end if;
      insert into public.item_barcodes(barcode, raw, item)
      values (r->>'barcode', coalesce(r->>'raw', r->>'barcode'), item_code)
      on conflict (barcode) do update
        set raw = excluded.raw, item = excluded.item
        where public.item_barcodes.item = excluded.item;
      get diagnostics barcode_changed = row_count;
      if barcode_changed = 0 then
        raise exception 'barcode_conflict' using errcode = '23505';
      end if;
    end if;
    n := n + 1;
  end loop;
  return n;
end
$$;

drop function if exists public.app_db_status(text);
create function public.app_db_status(p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare la text;
begin
  if public._session_admin_id(p_token) is null then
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

drop function if exists public.app_export_lines(text, int, int, timestamptz, text, int);
create function public.app_export_lines(
  p_token text,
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
  if public._session_admin_id(p_token) is null then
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

drop function if exists public.app_export_log(text, int, int, timestamptz, int, bigint);
create function public.app_export_log(
  p_token text,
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
  if public._session_admin_id(p_token) is null then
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

-- ===== 10. Grants =====
revoke execute on function public.app_open_order(text, text)                                           from public, anon, authenticated;
revoke execute on function public.app_heartbeat(text, text)                                            from public, anon, authenticated;
revoke execute on function public.app_release_order(text, text)                                        from public, anon, authenticated;
revoke execute on function public.app_force_unlock(text, text)                                         from public, anon, authenticated;
revoke execute on function public.app_approve_order(text, text)                                        from public, anon, authenticated;
revoke execute on function public.app_new_pallet(text, text)                                           from public, anon, authenticated;
revoke execute on function public.app_get_order_lines(text, text)                                      from public, anon, authenticated;
revoke execute on function public.app_confirm_item_count(text, text, text, numeric, numeric, numeric, timestamptz) from public, anon, authenticated;
revoke execute on function public.app_pallet_summary(text, text)                                       from public, anon, authenticated;
revoke execute on function public.app_pallet_detail(text, text)                                        from public, anon, authenticated;
revoke execute on function public.app_order_report(text, text)                                         from public, anon, authenticated;
revoke execute on function public.app_list_users(text)                                                 from public, anon, authenticated;
revoke execute on function public.app_create_user(text, text, text, text)                              from public, anon, authenticated;
revoke execute on function public.app_set_user_active(text, int, boolean)                              from public, anon, authenticated;
revoke execute on function public.app_reset_user_pin(text, int, text)                                  from public, anon, authenticated;
revoke execute on function public.app_update_user(text, int, text, text)                               from public, anon, authenticated;
revoke execute on function public.app_delete_user(text, int)                                           from public, anon, authenticated;
revoke execute on function public.app_import_export(text, text, jsonb)                                 from public, anon, authenticated;
revoke execute on function public.app_import_branches(text, jsonb)                                     from public, anon, authenticated;
revoke execute on function public.app_import_items(text, jsonb)                                        from public, anon, authenticated;
revoke execute on function public.app_db_status(text)                                                  from public, anon, authenticated;
revoke execute on function public.app_export_lines(text, int, int, timestamptz, text, int)              from public, anon, authenticated;
revoke execute on function public.app_export_log(text, int, int, timestamptz, int, bigint)              from public, anon, authenticated;

grant execute on function public.app_open_order(text, text)                                            to anon, authenticated;
grant execute on function public.app_heartbeat(text, text)                                             to anon, authenticated;
grant execute on function public.app_release_order(text, text)                                         to anon, authenticated;
grant execute on function public.app_force_unlock(text, text)                                          to anon, authenticated;
grant execute on function public.app_approve_order(text, text)                                         to anon, authenticated;
grant execute on function public.app_new_pallet(text, text)                                            to anon, authenticated;
grant execute on function public.app_get_order_lines(text, text)                                       to anon, authenticated;
grant execute on function public.app_confirm_item_count(text, text, text, numeric, numeric, numeric, timestamptz) to anon, authenticated;
grant execute on function public.app_pallet_summary(text, text)                                        to anon, authenticated;
grant execute on function public.app_pallet_detail(text, text)                                         to anon, authenticated;
grant execute on function public.app_order_report(text, text)                                          to anon, authenticated;
grant execute on function public.app_list_users(text)                                                  to anon, authenticated;
grant execute on function public.app_create_user(text, text, text, text)                               to anon, authenticated;
grant execute on function public.app_set_user_active(text, int, boolean)                               to anon, authenticated;
grant execute on function public.app_reset_user_pin(text, int, text)                                   to anon, authenticated;
grant execute on function public.app_update_user(text, int, text, text)                                to anon, authenticated;
grant execute on function public.app_delete_user(text, int)                                            to anon, authenticated;
grant execute on function public.app_import_export(text, text, jsonb)                                  to anon, authenticated;
grant execute on function public.app_import_branches(text, jsonb)                                      to anon, authenticated;
grant execute on function public.app_import_items(text, jsonb)                                         to anon, authenticated;
grant execute on function public.app_db_status(text)                                                   to anon, authenticated;
grant execute on function public.app_export_lines(text, int, int, timestamptz, text, int)               to anon, authenticated;
grant execute on function public.app_export_log(text, int, int, timestamptz, int, bigint)               to anon, authenticated;

notify pgrst, 'reload schema';
