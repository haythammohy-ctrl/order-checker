-- إدارة المستخدمين: صلاحية مدير، وإنشاء المستخدمين من التطبيق.
-- شغّله مرة واحدة في Supabase > SQL Editor (بعد schema.sql و migration_items.sql).

alter table public.checkers
  add column if not exists role text not null default 'checker';
do $$ begin
  alter table public.checkers add constraint checkers_role_chk check (role in ('admin', 'checker'));
exception when duplicate_object then null; end $$;

-- أول مستخدم (الأقدم) يصبح مديراً لو لا يوجد أي مدير
update public.checkers set role = 'admin'
where id = (select min(id) from public.checkers)
  and not exists (select 1 from public.checkers where role = 'admin');

-- مدير فقط. بيرجع id المستخدم أو null
create or replace function public._admin_id(p_pin text)
returns int language sql stable security definer
set search_path = public, extensions as $$
  select id from public.checkers
  where active and role = 'admin' and pin_hash = extensions.crypt(p_pin, pin_hash)
  limit 1
$$;
revoke all on function public._admin_id(text) from public, anon, authenticated;

-- تسجيل الدخول يرجّع الصلاحية كمان (تغيّر نوع الإرجاع، فنحذف الدالة القديمة)
drop function if exists public.app_login(text);
create function public.app_login(p_pin text)
returns table(id int, name text, role text) language sql security definer
set search_path = public, extensions as $$
  select c.id, c.name, c.role from public.checkers c
  where c.active and c.pin_hash = extensions.crypt(p_pin, c.pin_hash)
  limit 1
$$;

create or replace function public.app_list_users(p_pin text)
returns table(id int, name text, role text, active boolean)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._admin_id(p_pin) is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query select c.id, c.name, c.role, c.active from public.checkers c order by c.id;
end $$;

-- الرقم السري هو أداة الدخول الوحيدة، فلازم يكون فريد (4 إلى 8 أرقام)
create or replace function public._pin_in_use(p_new text)
returns boolean language sql stable security definer
set search_path = public, extensions as $$
  select exists (select 1 from public.checkers where pin_hash = extensions.crypt(p_new, pin_hash))
$$;
revoke all on function public._pin_in_use(text) from public, anon, authenticated;

create or replace function public._lock_pin_candidate(p_new_pin text)
returns void language plpgsql volatile security definer
set search_path = public, pg_temp as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('pin:' || p_new_pin, 0));
end $$;
revoke all on function public._lock_pin_candidate(text) from public, anon, authenticated;

create or replace function public.app_create_user(
  p_pin text, p_name text, p_new_pin text, p_role text default 'checker')
returns int language plpgsql security definer set search_path = public, extensions as $$
declare new_id int;
begin
  if public._admin_id(p_pin) is null then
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
end $$;

create or replace function public.app_set_user_active(p_pin text, p_user_id int, p_active boolean)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare me int;
begin
  me := public._admin_id(p_pin);
  if me is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if me = p_user_id and not p_active then
    raise exception 'self_deactivate' using errcode = '22023';
  end if;
  update public.checkers set active = p_active where id = p_user_id;
end $$;

create or replace function public.app_reset_user_pin(p_pin text, p_user_id int, p_new_pin text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._admin_id(p_pin) is null then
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
end $$;

-- صلاحيات التنفيذ
revoke execute on function public.app_login(text)                                from public, anon, authenticated;
revoke execute on function public.app_list_users(text)                           from public, anon, authenticated;
revoke execute on function public.app_create_user(text, text, text, text)        from public, anon, authenticated;
revoke execute on function public.app_set_user_active(text, int, boolean)        from public, anon, authenticated;
revoke execute on function public.app_reset_user_pin(text, int, text)            from public, anon, authenticated;
grant  execute on function public.app_login(text)                                to anon, authenticated;
grant  execute on function public.app_list_users(text)                           to anon, authenticated;
grant  execute on function public.app_create_user(text, text, text, text)        to anon, authenticated;
grant  execute on function public.app_set_user_active(text, int, boolean)        to anon, authenticated;
grant  execute on function public.app_reset_user_pin(text, int, text)            to anon, authenticated;
