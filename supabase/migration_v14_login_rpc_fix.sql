-- Fix the ambiguous output-column reference in app_login from migration v11.
-- Safe to apply after migration_v11_hotfix45.sql; does not replace later archive migrations.

create or replace function public.app_login(p_pin text, p_device_id text)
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
       where la.attempted_at < now() - interval '15 minutes'
       order by la.attempted_at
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
revoke execute on function public.app_login(text, text)
  from public, anon, authenticated;
grant execute on function public.app_login(text, text)
  to anon, authenticated;

notify pgrst, 'reload schema';
