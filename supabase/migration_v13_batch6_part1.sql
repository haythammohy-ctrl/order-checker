-- Batch 6, part 1: reporting, appearance support, and damage photo evidence.
-- Apply after migration_v12_batch5.sql.

alter table public.works
  add column if not exists damage_lines int not null default 0,
  add column if not exists missing_lines int not null default 0;

create or replace function public._refresh_work_counts(p_work_id text)
returns void
language sql
security definer
set search_path = public
as $$
  update public.works w
     set total_lines = coalesce(a.total, 0),
         reviewed_lines = coalesce(a.reviewed, 0),
         shortage_lines = coalesce(a.shortage, 0),
         damage_lines = coalesce(a.damage, 0),
         missing_lines = coalesce(a.missing, 0)
    from (
      select count(*)::int as total,
             count(*) filter (
               where coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
                 >= coalesce(l.picked_qty, l.requested_qty)
             )::int as reviewed,
             count(*) filter (where l.damage_qty + l.nf_qty > 0)::int as shortage,
             count(*) filter (where l.damage_qty > 0)::int as damage,
             count(*) filter (where l.nf_qty > 0)::int as missing
        from public.lines l
       where l.work_id = p_work_id
    ) a
   where w.work_id = p_work_id;
$$;
revoke all on function public._refresh_work_counts(text)
  from public, anon, authenticated;

update public.works w
   set damage_lines = coalesce(a.damage, 0),
       missing_lines = coalesce(a.missing, 0)
  from (
    select l.work_id,
           count(*) filter (where l.damage_qty > 0)::int as damage,
           count(*) filter (where l.nf_qty > 0)::int as missing
      from public.lines l
     group by l.work_id
  ) a
 where a.work_id = w.work_id;

drop function if exists public.app_list_orders(text, text, text, int);
create function public.app_list_orders(
  p_token text, p_status text default 'open', p_search text default '', p_limit int default 100)
returns table(
  work_id text, order_no text, store_name text,
  total_lines bigint, reviewed_lines bigint, shortage_lines bigint,
  damage_lines bigint, missing_lines bigint,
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
         w.damage_lines::bigint, w.missing_lines::bigint,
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
revoke all on function public.app_list_orders(text, text, text, int)
  from public, anon, authenticated;
grant execute on function public.app_list_orders(text, text, text, int)
  to anon, authenticated;

create or replace function public.app_shortage_slip(p_token text, p_work_id text)
returns table(
  line_no int, item text, description text, location text, barcode text,
  shortage_qty numeric, damage_qty numeric, not_found_qty numeric)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  admin_id int;
  approved_at timestamptz;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  admin_id := public._session_admin_id(p_token);
  select w.qc_approved_at into approved_at
    from public.works w where w.work_id = p_work_id;
  if not found then
    raise exception 'no_order';
  end if;
  if admin_id is null and approved_at is null then
    raise exception 'order_not_approved';
  end if;

  return query
  select l.line_no, l.item, coalesce(i.description, ''), l.location,
         coalesce((select min(b.raw) from public.item_barcodes b
                    where b.item = l.item), ''),
         greatest(coalesce(l.picked_qty, l.requested_qty)
           - coalesce(l.packed_qty, 0) - l.damage_qty - l.nf_qty, 0),
         l.damage_qty, l.nf_qty
    from public.lines l
    left join public.items i on i.item = l.item
   where l.work_id = p_work_id
     and (l.damage_qty > 0 or l.nf_qty > 0
       or greatest(coalesce(l.picked_qty, l.requested_qty)
           - coalesce(l.packed_qty, 0) - l.damage_qty - l.nf_qty, 0) > 0)
   order by l.line_no;
end
$$;
revoke all on function public.app_shortage_slip(text, text)
  from public, anon, authenticated;
grant execute on function public.app_shortage_slip(text, text)
  to anon, authenticated;

create table if not exists public.damage_photos (
  id            bigserial primary key,
  work_id       text not null references public.works(work_id) on delete cascade,
  line_no       int not null,
  pallet_no     text not null references public.pallets(pallet_no) on delete cascade,
  checker_id    int not null references public.checkers(id),
  reason        text not null,
  photo_base64  text,
  content_type  text not null default 'image/jpeg',
  created_at    timestamptz not null default now(),
  foreign key (work_id, line_no)
    references public.lines(work_id, line_no) on delete cascade,
  check (length(btrim(reason)) > 0),
  check (photo_base64 is null or length(photo_base64) between 4 and 600000)
);
create index if not exists damage_photos_work_created_idx
  on public.damage_photos(work_id, created_at desc);
alter table public.damage_photos enable row level security;

create or replace function public.app_attach_damage_photo(
  p_token text, p_work_id text, p_line_no int, p_pallet_no text,
  p_reason text, p_photo_base64 text)
returns bigint
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  admin_id int;
  w public.works%rowtype;
  photo_id bigint;
  item_code text;
  damaged_line_no int;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;
  admin_id := public._session_admin_id(p_token);
  select * into w from public.works where work_id = p_work_id for update;
  if not found then
    raise exception 'no_order';
  end if;
  if w.qc_approved_at is not null then
    raise exception 'already_approved';
  end if;
  if admin_id is null and w.locked_by is distinct from cid then
    raise exception 'locked';
  end if;
  if not exists (
    select 1 from public.pallets p
     where p.work_id = p_work_id
       and p.pallet_no = p_pallet_no
       and p.status = 'open'
  ) then
    raise exception 'no_pallet';
  end if;
  select l.item into item_code from public.lines l
   where l.work_id = p_work_id and l.line_no = p_line_no;
  if not found then
    raise exception 'no_line';
  end if;
  select min(l.line_no) into damaged_line_no
    from public.lines l
   where l.work_id = p_work_id and l.item = item_code and l.damage_qty > 0;
  if damaged_line_no is null then
    raise exception 'no_damage';
  end if;
  if length(btrim(coalesce(p_reason, ''))) = 0 then
    raise exception 'damage_reason_required';
  end if;
  if p_photo_base64 is not null
     and (length(p_photo_base64) not between 4 and 600000
       or p_photo_base64 !~ '^[A-Za-z0-9+/]+={0,2}$') then
    raise exception 'invalid_photo';
  end if;

  insert into public.damage_photos(
    work_id, line_no, pallet_no, checker_id, reason, photo_base64)
  values (
    p_work_id, damaged_line_no, p_pallet_no, cid, btrim(p_reason), p_photo_base64)
  returning id into photo_id;
  perform public._log_event(
    p_work_id, p_pallet_no, cid, 'damage_photo_attached',
    jsonb_build_object('line_no', damaged_line_no, 'photo_id', photo_id));
  return photo_id;
end
$$;
revoke all on function public.app_attach_damage_photo(text, text, int, text, text, text)
  from public, anon, authenticated;
grant execute on function public.app_attach_damage_photo(text, text, int, text, text, text)
  to anon, authenticated;

drop function if exists public.app_damage_photos(text, text);
create function public.app_damage_photos(p_token text, p_work_id text)
returns table(
  id bigint, line_no int, item text, reason text,
  checker_name text, created_at timestamptz, has_photo boolean)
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
  if not exists (select 1 from public.works w where w.work_id = p_work_id) then
    raise exception 'no_order';
  end if;
  if public._session_admin_id(p_token) is null
     and not exists (
       select 1 from public.works w
        where w.work_id = p_work_id
          and (w.qc_approved_at is not null or w.locked_by = cid)
     ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
  select d.id, d.line_no, l.item, d.reason, c.name, d.created_at,
         d.photo_base64 is not null
    from public.damage_photos d
    join public.lines l on l.work_id = d.work_id and l.line_no = d.line_no
    join public.checkers c on c.id = d.checker_id
   where d.work_id = p_work_id
   order by d.created_at desc
   limit 100;
end
$$;
revoke all on function public.app_damage_photos(text, text)
  from public, anon, authenticated;
grant execute on function public.app_damage_photos(text, text)
  to anon, authenticated;

create or replace function public.app_damage_photo(p_token text, p_photo_id bigint)
returns table(photo_base64 text, content_type text)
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
  if public._session_admin_id(p_token) is null
     and not exists (
       select 1 from public.damage_photos d
       join public.works w on w.work_id = d.work_id
       where d.id = p_photo_id
         and (w.qc_approved_at is not null or w.locked_by = cid)
     ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
  select d.photo_base64, d.content_type
    from public.damage_photos d
   where d.id = p_photo_id;
end
$$;
revoke all on function public.app_damage_photo(text, bigint)
  from public, anon, authenticated;
grant execute on function public.app_damage_photo(text, bigint)
  to anon, authenticated;

create or replace function public.app_reviewer_kpi(
  p_token text, p_day date, p_timezone text default 'Africa/Cairo')
returns table(
  reviewer_id int, reviewer_name text, shift_no int,
  lines_counted bigint, pieces_counted numeric,
  pallets_used bigint, active_minutes numeric)
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if public._session_admin_id(p_token) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_timezone is null or length(p_timezone) > 64 then
    raise exception 'invalid_timezone' using errcode = '22023';
  end if;

  return query
  with activity as (
    select c.checker_id, c.work_id, c.line_no, c.pallet_no, c.created_at,
           c.qty as pieces
      from public.line_counts c
      join public.lines l on l.work_id = c.work_id and l.line_no = c.line_no
     where not c.is_reversal and c.qty > 0
       and c.created_at >= (p_day::timestamp at time zone p_timezone)
       and c.created_at < ((p_day + 1)::timestamp at time zone p_timezone)
       and not exists (
         select 1 from public.count_undo_operations u
          where u.work_id = c.work_id and u.pallet_no = c.pallet_no
            and u.checker_id = c.checker_id and u.item = l.item
            and u.source_created_at = c.created_at
       )
    union all
    select e.checker_id, e.work_id, e.line_no, e.pallet_no, e.created_at,
           0::numeric
      from public.line_exceptions e
      join public.lines l on l.work_id = e.work_id and l.line_no = e.line_no
     where not e.is_reversal and e.delta > 0
       and e.created_at >= (p_day::timestamp at time zone p_timezone)
       and e.created_at < ((p_day + 1)::timestamp at time zone p_timezone)
       and not exists (
         select 1 from public.count_undo_operations u
          where u.work_id = e.work_id and u.pallet_no = e.pallet_no
            and u.checker_id = e.checker_id and u.item = l.item
            and u.source_created_at = e.created_at
       )
  ), slotted as (
    select a.*,
           case
             when extract(hour from (a.created_at at time zone p_timezone)) >= 8
              and extract(hour from (a.created_at at time zone p_timezone)) < 16 then 1
             when extract(hour from (a.created_at at time zone p_timezone)) >= 16 then 2
             else 3
           end as shift_no
      from activity a
  )
  select s.checker_id, c.name, s.shift_no,
         count(distinct (s.work_id, s.line_no)),
         coalesce(sum(s.pieces), 0),
         count(distinct s.pallet_no),
         round((extract(epoch from (max(s.created_at) - min(s.created_at))) / 60)::numeric, 1)
    from slotted s
    join public.checkers c on c.id = s.checker_id
   group by s.checker_id, c.name, s.shift_no
   order by c.name, s.shift_no;
end
$$;
revoke all on function public.app_reviewer_kpi(text, date, text)
  from public, anon, authenticated;
grant execute on function public.app_reviewer_kpi(text, date, text)
  to anon, authenticated;

-- Extend the atomic archive contract so attached evidence is preserved before deletion.
drop function if exists public.archive_delete_work(text, jsonb, int, int, int, int, int);
drop function if exists public.archive_delete_work(text, jsonb, bigint, bigint, bigint, bigint);
create or replace function public.archive_delete_work(
  p_work_id text,
  p_line_snapshot jsonb,
  p_count_rows int,
  p_exception_rows int,
  p_event_rows int,
  p_pallet_rows int,
  p_incident_rows int,
  p_damage_photo_rows int)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  w public.works%rowtype;
  actual_counts bigint;
  actual_exceptions bigint;
  actual_events bigint;
  actual_pallets bigint;
  actual_incidents bigint;
  actual_damage_photos bigint;
  expected_lines int;
  actual_lines int;
begin
  if coalesce(btrim(p_work_id), '') = '' then return false; end if;
  select * into w from public.works where work_id = p_work_id for update;
  if not found then return false; end if;
  if w.qc_approved_at is null then return false; end if;
  if w.locked_by is not null
     and w.lock_seen_at > now() - interval '10 minutes' then return false; end if;

  select count(*) into expected_lines
    from jsonb_array_elements(coalesce(p_line_snapshot, '[]'::jsonb));
  select count(*) into actual_lines from public.lines where work_id = p_work_id;
  if expected_lines <> actual_lines then return false; end if;
  if exists (
    select 1
      from jsonb_to_recordset(coalesce(p_line_snapshot, '[]'::jsonb))
        as s(line_no int, item text, location text, requested_qty numeric,
             pick_status text, picked_qty numeric, packed_qty numeric,
             packed_by int, damage_qty numeric, nf_qty numeric)
      full join public.lines l on l.work_id = p_work_id and l.line_no = s.line_no
     where l.line_no is null
        or s.item is distinct from l.item
        or s.location is distinct from l.location
        or s.requested_qty is distinct from l.requested_qty
        or s.pick_status is distinct from l.pick_status
        or s.picked_qty is distinct from l.picked_qty
        or s.packed_qty is distinct from l.packed_qty
        or s.packed_by is distinct from l.packed_by
        or s.damage_qty is distinct from l.damage_qty
        or s.nf_qty is distinct from l.nf_qty
  ) then return false; end if;

  if exists (
    select 1 from public.lines l
     where l.work_id = p_work_id
       and coalesce(l.packed_qty, 0) + l.damage_qty + l.nf_qty
           < coalesce(l.picked_qty, l.requested_qty)
  ) then return false; end if;

  select count(*) into actual_counts from public.line_counts where work_id = p_work_id;
  select count(*) into actual_exceptions from public.line_exceptions where work_id = p_work_id;
  select count(*) into actual_events from public.order_events where work_id = p_work_id;
  select count(*) into actual_pallets from public.pallets where work_id = p_work_id;
  select count(*) into actual_incidents from public.scan_incidents where work_id = p_work_id;
  select count(*) into actual_damage_photos from public.damage_photos where work_id = p_work_id;
  if actual_counts <> p_count_rows or actual_exceptions <> p_exception_rows
     or actual_events <> p_event_rows or actual_pallets <> p_pallet_rows
     or actual_incidents <> p_incident_rows
     or actual_damage_photos <> p_damage_photo_rows then
    return false;
  end if;

  insert into public.archived_works(work_id, order_no)
  values (p_work_id, w.order_no);
  delete from public.order_events where work_id = p_work_id;
  delete from public.scan_incidents where work_id = p_work_id;
  delete from public.damage_photos where work_id = p_work_id;
  delete from public.line_exceptions where work_id = p_work_id;
  delete from public.line_counts where work_id = p_work_id;
  delete from public.pallets where work_id = p_work_id;
  delete from public.lines where work_id = p_work_id;
  delete from public.works where work_id = p_work_id;
  return true;
end
$$;
revoke all on function public.archive_delete_work(text, jsonb, int, int, int, int, int, int)
  from public, anon, authenticated;
grant execute on function public.archive_delete_work(text, jsonb, int, int, int, int, int, int)
  to service_role;

notify pgrst, 'reload schema';
