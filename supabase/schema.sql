-- مراجع الأوردر: جداول ودوال Supabase (للتجربة ببيانات تجريبية)
-- شغّل الملف كله مرة واحدة من Supabase > SQL Editor.
--
-- فكرة الأمان: الجداول مقفولة بالكامل على التطبيق (RLS من غير أي policy).
-- التطبيق بيكلّم الدوال app_* بس، وكل دالة بتتحقق من PIN الـ Checker.
-- سكريبت الاستيراد بيستخدم service_role key (على جهازك بس، مش جوه التطبيق).

create extension if not exists pgcrypto with schema extensions;

-- ===== الجداول =====
create table if not exists public.works (
  work_id    text primary key,
  order_no   text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.lines (
  work_id       text    not null references public.works(work_id) on delete cascade,
  line_no       int     not null,
  item          text    not null,
  location      text    not null default '',
  requested_qty numeric not null,              -- من التصدير الأول
  pick_status   text    not null default 'Open',
  picked_qty    numeric,                       -- من التصدير التاني: Closed = اتبك بالكمية كاملة
  packed_qty    numeric,                       -- عدّ الـ Checker
  packed_by     int,
  packed_at     timestamptz,
  primary key (work_id, line_no)
);

create table if not exists public.checkers (
  id       serial  primary key,
  name     text    not null,
  pin_hash text    not null,
  active   boolean not null default true
);

create table if not exists public.count_log (
  id         bigserial primary key,
  work_id    text    not null,
  line_no    int     not null,
  qty        numeric,
  checker_id int     not null,
  client_ts  timestamptz,
  created_at timestamptz not null default now()
);

alter table public.works     enable row level security;
alter table public.lines     enable row level security;
alter table public.checkers  enable row level security;
alter table public.count_log enable row level security;

-- ===== دوال مساعدة =====
create or replace function public._checker_id(p_pin text)
returns int language sql stable security definer
set search_path = public, extensions as $$
  select id from public.checkers
  where active and pin_hash = extensions.crypt(p_pin, pin_hash)
  limit 1
$$;
revoke all on function public._checker_id(text) from public, anon, authenticated;

-- ===== دوال التطبيق (Checker) =====
create or replace function public.app_login(p_pin text)
returns table(id int, name text) language sql security definer
set search_path = public, extensions as $$
  select c.id, c.name from public.checkers c
  where c.active and c.pin_hash = extensions.crypt(p_pin, c.pin_hash)
  limit 1
$$;

create or replace function public.app_list_works(p_pin text)
returns table(work_id text, order_no text, total_lines bigint, packed_lines bigint)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._checker_id(p_pin) is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  return query
    select w.work_id, w.order_no, count(l.line_no), count(l.packed_qty)
    from public.works w
    left join public.lines l on l.work_id = w.work_id
    group by w.work_id, w.order_no, w.created_at
    order by w.created_at desc;
end $$;

create or replace function public.app_get_lines(p_pin text, p_work_id text)
returns setof public.lines
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._checker_id(p_pin) is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  return query select * from public.lines where work_id = p_work_id order by line_no;
end $$;

-- p_qty = null يعني مسح العدّ. آخر كتابة هي اللي بتكسب.
create or replace function public.app_submit_count(
  p_pin text, p_work_id text, p_line_no int, p_qty numeric,
  p_client_ts timestamptz default now())
returns void language plpgsql security definer set search_path = public, extensions as $$
declare cid int;
begin
  cid := public._checker_id(p_pin);
  if cid is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  update public.lines
     set packed_qty = p_qty,
         packed_by  = case when p_qty is null then null else cid end,
         packed_at  = case when p_qty is null then null else now() end
   where work_id = p_work_id and line_no = p_line_no;
  insert into public.count_log(work_id, line_no, qty, checker_id, client_ts)
  values (p_work_id, p_line_no, p_qty, cid, p_client_ts);
end $$;

-- ===== استيراد التصدير (service_role بس) =====
-- p_mode = 'requested': التصدير الأول، بيعمل الأسطر ويثبّت Requested
-- p_mode = 'picked'   : التصدير التاني، بيحدّث الحالة وPicked (Closed فقط)
create or replace function public.import_export(p_mode text, p_rows jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0;
begin
  if p_mode not in ('requested', 'picked') then
    raise exception 'mode must be requested or picked';
  end if;
  for r in select * from jsonb_array_elements(p_rows) loop
    insert into public.works(work_id, order_no)
    values (r->>'work_id', r->>'order_no')
    on conflict (work_id) do nothing;

    if p_mode = 'requested' then
      insert into public.lines(work_id, line_no, item, location, requested_qty, pick_status)
      values (r->>'work_id', (r->>'line_no')::int, r->>'item', coalesce(r->>'location', ''),
              (r->>'qty')::numeric, coalesce(r->>'status', 'Open'))
      on conflict (work_id, line_no) do update
        set item = excluded.item, location = excluded.location,
            requested_qty = excluded.requested_qty;
    else
      update public.lines
         set pick_status = coalesce(r->>'status', 'Open'),
             picked_qty  = case when r->>'status' = 'Closed' then (r->>'qty')::numeric else null end
       where work_id = r->>'work_id' and line_no = (r->>'line_no')::int;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

-- ===== صلاحيات التنفيذ =====
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.app_login(text)                                   to anon, authenticated;
grant execute on function public.app_list_works(text)                              to anon, authenticated;
grant execute on function public.app_get_lines(text, text)                         to anon, authenticated;
grant execute on function public.app_submit_count(text, text, int, numeric, timestamptz) to anon, authenticated;
grant execute on function public.import_export(text, jsonb)                        to service_role;

-- ===== تقرير الفروق (للاستعلام من لوحة Supabase أو من SSMS بعد النقل) =====
create or replace view public.v_diff as
select w.order_no, l.work_id, l.line_no, l.item, l.location,
       l.requested_qty, l.picked_qty, l.packed_qty,
       l.picked_qty - l.requested_qty                  as pick_diff,   -- سالب = نقص في البيك
       l.packed_qty - coalesce(l.picked_qty, l.requested_qty) as pack_diff,   -- فرق التجهيز
       c.name as packed_by_name, l.packed_at
from public.lines l
join public.works w on w.work_id = l.work_id
left join public.checkers c on c.id = l.packed_by;
revoke all on public.v_diff from anon, authenticated;

-- ===== مثال: أضف Checker تجريبي (غيّر الاسم والـ PIN) =====
-- insert into public.checkers(name, pin_hash)
-- values ('تجربة 1', extensions.crypt('1234', extensions.gen_salt('bf')));
