-- النسخة 2: الفروع، البالتات، العدّ على مرات، NOT FOUND / DAMAGE، قفل الأوردر، وسجل بالأوقات.
-- شغّله مرة واحدة في Supabase > SQL Editor (بعد schema.sql و migration_items.sql و migration_users.sql).
-- تنبيه: بيمسح العدّ التجريبي القديم (بتتحافظ الأصناف والباركودات والأوردرات والمستخدمين).

create extension if not exists pgcrypto with schema extensions;

-- ===== مسح العدّ التجريبي (فقط عند الترقية الأولى من v1 قبل وجود جدول البالتات) + الدوال القديمة =====
do $$
begin
  if to_regclass('public.pallets') is null then
    update public.lines set packed_qty = null, packed_by = null, packed_at = null;
    delete from public.count_log;
  end if;
end $$;
drop function if exists public.app_submit_count(text, text, int, numeric, timestamptz);
drop function if exists public.app_get_lines(text, text);
drop function if exists public.app_list_works(text);
drop function if exists public.app_get_order_lines(text, text);
drop view if exists public.v_diff;

-- ===== الفروع (من شيت Google) =====
create table if not exists public.branches (
  order_no   text primary key,            -- ST101998 (بحروف كبيرة ومن غير مسافات)
  store_name text not null,
  updated_at timestamptz not null default now()
);
create table if not exists public.app_settings (
  key   text primary key,
  value text not null
);

-- ===== أعمدة جديدة =====
alter table public.works
  add column if not exists pallet_seq   int not null default 0,
  add column if not exists locked_by    int references public.checkers(id),
  add column if not exists locked_at    timestamptz,
  add column if not exists lock_seen_at timestamptz;

alter table public.lines
  add column if not exists damage_qty numeric not null default 0,
  add column if not exists nf_qty     numeric not null default 0;

-- ===== البالتات =====
create table if not exists public.pallets (
  pallet_no  text primary key,            -- ST101998-00001
  work_id    text not null references public.works(work_id) on delete cascade,
  seq        int  not null,
  status     text not null default 'open' check (status in ('open', 'closed')),
  created_by int  not null,
  created_at timestamptz not null default now(),
  closed_by  int,
  closed_at  timestamptz,
  unique (work_id, seq)
);

-- ===== كل إدخال عدّ لوحده (بيتجمعوا) =====
create table if not exists public.line_counts (
  id         bigserial primary key,
  work_id    text not null,
  line_no    int  not null,
  pallet_no  text not null references public.pallets(pallet_no) on delete cascade,
  qty        numeric not null check (qty > 0),
  checker_id int  not null,
  client_ts  timestamptz,
  created_at timestamptz not null default now(),
  foreign key (work_id, line_no) references public.lines(work_id, line_no) on delete cascade
);
create index if not exists line_counts_line_idx on public.line_counts(work_id, line_no);

-- ===== NOT FOUND / DAMAGE كدفتر بالإشارة: + تسجيل، - مسح (لما الكمية تتلاقى) =====
create table if not exists public.line_exceptions (
  id         bigserial primary key,
  work_id    text not null,
  line_no    int  not null,
  reason     text not null check (reason in ('not_found', 'damage')),
  delta      numeric not null check (delta <> 0),
  checker_id int  not null,
  pallet_no  text,
  client_ts  timestamptz,
  created_at timestamptz not null default now(),
  foreign key (work_id, line_no) references public.lines(work_id, line_no) on delete cascade
);
create index if not exists line_exceptions_line_idx on public.line_exceptions(work_id, line_no);

-- ===== سجل أحداث الأوردر (فتح، قفل، بالتة، فك) =====
create table if not exists public.order_events (
  id         bigserial primary key,
  work_id    text not null,
  pallet_no  text,
  checker_id int,
  event      text not null,
  detail     jsonb,
  created_at timestamptz not null default now()
);
create index if not exists order_events_work_idx on public.order_events(work_id);

alter table public.branches        enable row level security;
alter table public.app_settings    enable row level security;
alter table public.pallets         enable row level security;
alter table public.line_counts     enable row level security;
alter table public.line_exceptions enable row level security;
alter table public.order_events    enable row level security;

-- ===== مساعدات =====
create or replace function public._lock_ttl() returns interval
language sql immutable as $$ select interval '10 minutes' $$;

create or replace function public._log_event(p_work text, p_pallet text, p_checker int, p_event text, p_detail jsonb default null)
returns void language sql security definer set search_path = public as $$
  insert into public.order_events(work_id, pallet_no, checker_id, event, detail)
  values (p_work, p_pallet, p_checker, p_event, p_detail)
$$;
revoke all on function public._lock_ttl()                                     from public, anon, authenticated;
revoke all on function public._log_event(text, text, int, text, jsonb)        from public, anon, authenticated;

-- (تمت إزالة دالة import_branches القديمة واستبدالها بدالة app_import_branches المحمية بـ PIN المدير في migration_v3.sql)

-- ===== قائمة الطلبات =====
create or replace function public.app_list_orders(
  p_pin text, p_status text default 'open', p_search text default '', p_limit int default 100)
returns table(
  work_id text, order_no text, store_name text,
  total_lines bigint, reviewed_lines bigint, shortage_lines bigint,
  locked_by_name text, locked_by_me boolean, created_at timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
declare cid int;
begin
  cid := public._checker_id(p_pin);
  if cid is null then raise exception 'invalid pin' using errcode = '28000'; end if;
  return query
  with agg as (
    select l.work_id as wid,
           count(*) as total,
           count(*) filter (where coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
                                  >= coalesce(l.picked_qty, l.requested_qty)) as reviewed,
           count(*) filter (where l.damage_qty + l.nf_qty > 0) as shortc
    from public.lines l
    group by l.work_id
  )
  select w.work_id, w.order_no, b.store_name,
         a.total, a.reviewed, a.shortc,
         case when w.locked_by is not null and w.lock_seen_at > now() - public._lock_ttl()
              then c.name end,
         coalesce(w.locked_by = cid and w.lock_seen_at > now() - public._lock_ttl(), false),
         w.created_at
  from public.works w
  join agg a on a.wid = w.work_id
  left join public.branches b on b.order_no = upper(btrim(w.order_no))
  left join public.checkers c on c.id = w.locked_by
  where (p_status = 'all' or a.reviewed < a.total)
    and (coalesce(p_search, '') = ''
         or w.order_no ilike '%' || p_search || '%'
         or coalesce(b.store_name, '') ilike '%' || p_search || '%')
  order by (a.reviewed >= a.total), w.created_at desc
  limit greatest(1, least(p_limit, 500));
end $$;

-- ===== فتح أوردر: قفل + بالتة تلقائية =====
create or replace function public.app_open_order(p_pin text, p_work_id text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare cid int; w public.works%rowtype; pal public.pallets%rowtype; holder text; n int;
begin
  cid := public._checker_id(p_pin);
  if cid is null then raise exception 'invalid pin' using errcode = '28000'; end if;
  select * into w from public.works where work_id = p_work_id for update;
  if not found then return jsonb_build_object('status', 'no_order'); end if;

  if w.locked_by is not null and w.locked_by <> cid and w.lock_seen_at > now() - public._lock_ttl() then
    select name into holder from public.checkers where id = w.locked_by;
    return jsonb_build_object('status', 'locked', 'locked_by', holder);
  end if;

  if w.locked_by is not null and w.locked_by <> cid then
    perform public._log_event(p_work_id, null, cid, 'lock_taken_over',
                              jsonb_build_object('previous', w.locked_by));
  end if;
  update public.works
     set locked_by = cid,
         locked_at = case when locked_by is distinct from cid then now() else locked_at end,
         lock_seen_at = now()
   where work_id = p_work_id;
  perform public._log_event(p_work_id, null, cid, 'open');

  select * into pal from public.pallets
   where work_id = p_work_id and status = 'open' order by seq desc limit 1;
  if not found then
    update public.works set pallet_seq = pallet_seq + 1
     where work_id = p_work_id returning pallet_seq into n;
    insert into public.pallets(pallet_no, work_id, seq, created_by)
    values (w.order_no || '-' || lpad(n::text, 5, '0'), p_work_id, n, cid)
    returning * into pal;
    perform public._log_event(p_work_id, pal.pallet_no, cid, 'pallet_created');
  end if;
  return jsonb_build_object('status', 'ok', 'pallet_no', pal.pallet_no);
end $$;

create or replace function public.app_heartbeat(p_pin text, p_work_id text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare cid int; hit int;
begin
  cid := public._checker_id(p_pin);
  if cid is null then raise exception 'invalid pin' using errcode = '28000'; end if;
  update public.works set lock_seen_at = now()
   where work_id = p_work_id and locked_by = cid;
  get diagnostics hit = row_count;
  return hit > 0;
end $$;

create or replace function public.app_release_order(p_pin text, p_work_id text)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare cid int; hit int;
begin
  cid := public._checker_id(p_pin);
  if cid is null then raise exception 'invalid pin' using errcode = '28000'; end if;
  update public.works set locked_by = null where work_id = p_work_id and locked_by = cid;
  get diagnostics hit = row_count;
  if hit > 0 then perform public._log_event(p_work_id, null, cid, 'release'); end if;
end $$;

create or replace function public.app_force_unlock(p_pin text, p_work_id text)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare aid int;
begin
  aid := public._admin_id(p_pin);
  if aid is null then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.works set locked_by = null where work_id = p_work_id;
  perform public._log_event(p_work_id, null, aid, 'force_unlock');
end $$;

-- ===== بالتة جديدة: بتقفل الحالية (لازم فيها عدّ) وتفتح اللي بعدها =====
create or replace function public.app_new_pallet(p_pin text, p_work_id text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare cid int; w public.works%rowtype; pal public.pallets%rowtype; n int; newpal public.pallets%rowtype;
begin
  cid := public._checker_id(p_pin);
  if cid is null then raise exception 'invalid pin' using errcode = '28000'; end if;
  select * into w from public.works where work_id = p_work_id for update;
  if not found then return jsonb_build_object('status', 'no_order'); end if;
  if w.locked_by is distinct from cid then return jsonb_build_object('status', 'locked'); end if;

  select * into pal from public.pallets
   where work_id = p_work_id and status = 'open' order by seq desc limit 1;
  if found then
    if not exists (select 1 from public.line_counts c where c.pallet_no = pal.pallet_no) then
      return jsonb_build_object('status', 'empty', 'pallet_no', pal.pallet_no);
    end if;
    update public.pallets set status = 'closed', closed_by = cid, closed_at = now()
     where pallet_no = pal.pallet_no;
    perform public._log_event(p_work_id, pal.pallet_no, cid, 'pallet_closed');
  end if;

  update public.works set pallet_seq = pallet_seq + 1, lock_seen_at = now()
   where work_id = p_work_id returning pallet_seq into n;
  insert into public.pallets(pallet_no, work_id, seq, created_by)
  values (w.order_no || '-' || lpad(n::text, 5, '0'), p_work_id, n, cid)
  returning * into newpal;
  perform public._log_event(p_work_id, newpal.pallet_no, cid, 'pallet_created');
  return jsonb_build_object('status', 'ok', 'pallet_no', newpal.pallet_no);
end $$;

-- ===== سطور الأوردر للكارت (من غير الكمية المتوقعة: عدّ أعمى) =====
create or replace function public.app_get_order_lines(p_pin text, p_work_id text)
returns table(
  line_no int, item text, description text, barcodes text[],
  counted numeric, damage numeric, not_found numeric,
  reviewed boolean, has_pick boolean)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._checker_id(p_pin) is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  return query
    select l.line_no, l.item, coalesce(i.description, ''),
           coalesce((select array_agg(b.barcode order by b.barcode)
                     from public.item_barcodes b where b.item = l.item), '{}'::text[]),
           coalesce(l.packed_qty, 0), l.damage_qty, l.nf_qty,
           coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty >= coalesce(l.picked_qty, l.requested_qty),
           l.picked_qty is not null
    from public.lines l
    left join public.items i on i.item = l.item
    where l.work_id = p_work_id
    order by l.line_no;
end $$;

-- ===== تأكيد كمية =====
-- status: ok | over | shortage | locked | no_pallet | no_line | invalid
-- لو الكمية أقل من المتاح ومفيش تصنيف كافي للناقص (p_nf + p_damage <> gap) بيرجّع shortage من غير ما يسجل حاجة،
-- والتطبيق يعيد النداء بنفس الكمية ومعاها p_nf و p_damage.
create or replace function public.app_confirm_count(
  p_pin text, p_work_id text, p_line_no int, p_qty numeric,
  p_nf numeric default 0, p_damage numeric default 0,
  p_client_ts timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  cid int; w public.works%rowtype; l public.lines%rowtype; pal public.pallets%rowtype;
  expected numeric; packed numeric; dmg numeric; nf numeric;
  available numeric; clear_q numeric; gap numeric; new_packed numeric;
begin
  cid := public._checker_id(p_pin);
  if cid is null then raise exception 'invalid pin' using errcode = '28000'; end if;
  if p_qty is null or p_qty < 0 or coalesce(p_nf, 0) < 0 or coalesce(p_damage, 0) < 0 then
    return jsonb_build_object('status', 'invalid');
  end if;
  p_nf := coalesce(p_nf, 0); p_damage := coalesce(p_damage, 0);

  select * into w from public.works where work_id = p_work_id for update;
  if not found then return jsonb_build_object('status', 'no_line'); end if;
  if w.locked_by is distinct from cid then
    if w.locked_by is not null and w.lock_seen_at > now() - public._lock_ttl() then
      return jsonb_build_object('status', 'locked');
    end if;
    update public.works set locked_by = cid, locked_at = now(), lock_seen_at = now()
     where work_id = p_work_id;
    perform public._log_event(p_work_id, null, cid, 'lock_taken_over');
  else
    update public.works set lock_seen_at = now() where work_id = p_work_id;
  end if;

  select * into pal from public.pallets
   where work_id = p_work_id and status = 'open' order by seq desc limit 1;
  if not found then return jsonb_build_object('status', 'no_pallet'); end if;

  select * into l from public.lines
   where work_id = p_work_id and line_no = p_line_no for update;
  if not found then return jsonb_build_object('status', 'no_line'); end if;

  expected := coalesce(l.picked_qty, l.requested_qty);
  packed := coalesce(l.packed_qty, 0);
  dmg := l.damage_qty;
  nf := l.nf_qty;
  available := expected - packed - dmg;

  if p_qty > available then
    return jsonb_build_object('status', 'over', 'available', available);
  end if;

  clear_q := least(nf, p_qty);                       -- الكمية الجديدة بتمسح NOT FOUND الأول
  new_packed := packed + p_qty;
  gap := expected - new_packed - dmg - (nf - clear_q);

  if gap > 0 then
    if p_nf + p_damage <> gap then
      return jsonb_build_object('status', 'shortage', 'expected', expected,
                                'counted_total', new_packed, 'gap', gap);
    end if;
  elsif p_nf + p_damage <> 0 then
    return jsonb_build_object('status', 'invalid');
  end if;

  if p_qty > 0 then
    insert into public.line_counts(work_id, line_no, pallet_no, qty, checker_id, client_ts)
    values (p_work_id, p_line_no, pal.pallet_no, p_qty, cid, p_client_ts);
  end if;
  if clear_q > 0 then
    insert into public.line_exceptions(work_id, line_no, reason, delta, checker_id, pallet_no, client_ts)
    values (p_work_id, p_line_no, 'not_found', -clear_q, cid, pal.pallet_no, p_client_ts);
  end if;
  if p_nf > 0 then
    insert into public.line_exceptions(work_id, line_no, reason, delta, checker_id, pallet_no, client_ts)
    values (p_work_id, p_line_no, 'not_found', p_nf, cid, pal.pallet_no, p_client_ts);
  end if;
  if p_damage > 0 then
    insert into public.line_exceptions(work_id, line_no, reason, delta, checker_id, pallet_no, client_ts)
    values (p_work_id, p_line_no, 'damage', p_damage, cid, pal.pallet_no, p_client_ts);
  end if;

  update public.lines
     set packed_qty = case when p_qty > 0 then coalesce(packed_qty, 0) + p_qty else packed_qty end,
         nf_qty     = nf - clear_q + p_nf,
         damage_qty = damage_qty + p_damage,
         packed_by  = cid,
         packed_at  = now()
   where work_id = p_work_id and line_no = p_line_no;

  return jsonb_build_object('status', 'ok', 'pallet_no', pal.pallet_no, 'cleared_nf', clear_q);
end $$;

-- ===== ملخص البالتات =====
create or replace function public.app_pallet_summary(p_pin text, p_work_id text)
returns table(pallet_no text, seq int, status text, units numeric, line_count bigint,
              created_at timestamptz, closed_at timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._checker_id(p_pin) is null then
    raise exception 'invalid pin' using errcode = '28000';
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

-- ===== تقرير الفروق (للاستعلام من لوحة Supabase) =====
create view public.v_diff as
select w.order_no, b.store_name, l.work_id, l.line_no, l.item, i.description,
       l.requested_qty, l.picked_qty,
       coalesce(l.picked_qty, l.requested_qty) as expected_qty,
       coalesce(l.packed_qty, 0) as packed_qty, l.damage_qty, l.nf_qty,
       coalesce(l.picked_qty, l.requested_qty) - coalesce(l.packed_qty, 0) - l.damage_qty - l.nf_qty as unaccounted_qty,
       c.name as last_checker, l.packed_at
from public.lines l
join public.works w on w.work_id = l.work_id
left join public.items i on i.item = l.item
left join public.branches b on b.order_no = upper(btrim(w.order_no))
left join public.checkers c on c.id = l.packed_by;
revoke all on public.v_diff from anon, authenticated;

-- ===== صلاحيات التنفيذ =====
revoke execute on function public.app_list_orders(text, text, text, int)                               from public, anon, authenticated;
revoke execute on function public.app_open_order(text, text)                                           from public, anon, authenticated;
revoke execute on function public.app_heartbeat(text, text)                                            from public, anon, authenticated;
revoke execute on function public.app_release_order(text, text)                                        from public, anon, authenticated;
revoke execute on function public.app_force_unlock(text, text)                                         from public, anon, authenticated;
revoke execute on function public.app_new_pallet(text, text)                                           from public, anon, authenticated;
revoke execute on function public.app_get_order_lines(text, text)                                      from public, anon, authenticated;
revoke execute on function public.app_confirm_count(text, text, int, numeric, numeric, numeric, timestamptz) from public, anon, authenticated;
revoke execute on function public.app_pallet_summary(text, text)                                       from public, anon, authenticated;

grant execute on function public.app_list_orders(text, text, text, int)                                to anon, authenticated;
grant execute on function public.app_open_order(text, text)                                            to anon, authenticated;
grant execute on function public.app_heartbeat(text, text)                                             to anon, authenticated;
grant execute on function public.app_release_order(text, text)                                         to anon, authenticated;
grant execute on function public.app_force_unlock(text, text)                                          to anon, authenticated;
grant execute on function public.app_new_pallet(text, text)                                            to anon, authenticated;
grant execute on function public.app_get_order_lines(text, text)                                       to anon, authenticated;
grant execute on function public.app_confirm_count(text, text, int, numeric, numeric, numeric, timestamptz) to anon, authenticated;
grant execute on function public.app_pallet_summary(text, text)                                        to anon, authenticated;
