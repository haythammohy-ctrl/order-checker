-- Blind-count privacy hardening.
-- Keep the existing transaction implementation as an internal helper, but
-- replace public RPC responses and reviewer line status with privacy-safe values.

alter function public.app_confirm_item_count(
  text, text, text, numeric, numeric, numeric, timestamptz, text, boolean
) rename to app_confirm_item_count_v14_impl;

revoke all on function public.app_confirm_item_count_v14_impl(
  text, text, text, numeric, numeric, numeric, timestamptz, text, boolean
) from public, anon, authenticated;

create or replace function public.app_confirm_item_count(
  p_token text,
  p_work_id text,
  p_item text,
  p_qty numeric,
  p_nf numeric default 0,
  p_damage numeric default 0,
  p_client_ts timestamptz default now(),
  p_tx_id text default null,
  p_recount boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cid int;
  w public.works%rowtype;
  pal_count int;
  source_count bigint;
  expected numeric;
  packed numeric;
  damage_total numeric;
  nf_total numeric;
  available numeric;
  clear_total numeric;
  gap numeric;
  damage_input numeric;
  automatic_nf numeric;
  raw_result jsonb;
  saved_work_id text;
  saved_item text;
begin
  cid := public._session_checker_id(p_token);
  if cid is null then
    raise exception 'invalid session' using errcode = '28000';
  end if;

  if p_tx_id is not null and btrim(p_tx_id) <> '' then
    select work_id, item, result
      into saved_work_id, saved_item, raw_result
      from public.confirm_tx
     where tx_id = p_tx_id;
    if found then
      if saved_work_id <> p_work_id or saved_item <> p_item then
        return jsonb_build_object('status', 'invalid');
      end if;
      return jsonb_build_object(
        'status', coalesce(raw_result->>'status', 'invalid'),
        'pallet_no', raw_result->'pallet_no',
        'cleared_nf', raw_result->'cleared_nf');
    end if;
  end if;

  if coalesce(btrim(p_item), '') = ''
     or p_qty is null or p_qty < 0 or p_qty <> trunc(p_qty)
     or coalesce(p_damage, 0) < 0
     or coalesce(p_damage, 0) <> trunc(coalesce(p_damage, 0)) then
    return jsonb_build_object('status', 'invalid');
  end if;

  damage_input := coalesce(p_damage, 0);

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

  select count(*) into pal_count
  from public.pallets
  where work_id = p_work_id and status = 'open';
  if pal_count = 0 then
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
    if not coalesce(p_recount, false) then
      return jsonb_build_object('status', 'recount_required');
    end if;

    raw_result := public.app_confirm_item_count_v14_impl(
      p_token, p_work_id, p_item, p_qty, 0, damage_input,
      p_client_ts, p_tx_id, p_recount);
    if coalesce(raw_result->>'status', '') = 'over' then
      return jsonb_build_object('status', 'over');
    end if;
    return jsonb_build_object(
      'status', coalesce(raw_result->>'status', 'invalid'));
  end if;

  clear_total := least(nf_total, p_qty);
  gap := expected - packed - p_qty - damage_total - (nf_total - clear_total);

  if gap > 0 and not coalesce(p_recount, false) then
    return jsonb_build_object('status', 'shortage');
  end if;

  if gap > 0 then
    if damage_input > gap then
      return jsonb_build_object('status', 'shortage');
    end if;
    automatic_nf := gap - damage_input;
  else
    automatic_nf := 0;
  end if;

  if damage_input > gap and gap <= 0 then
    return jsonb_build_object('status', 'invalid');
  end if;

  raw_result := public.app_confirm_item_count_v14_impl(
    p_token, p_work_id, p_item, p_qty, automatic_nf, damage_input,
    p_client_ts, p_tx_id, p_recount);

  return jsonb_build_object(
    'status', coalesce(raw_result->>'status', 'invalid'),
    'pallet_no', raw_result->'pallet_no',
    'cleared_nf', raw_result->'cleared_nf');
end
$$;

revoke all on function public.app_confirm_item_count(
  text, text, text, numeric, numeric, numeric, timestamptz, text, boolean
) from public, anon, authenticated;
grant execute on function public.app_confirm_item_count(
  text, text, text, numeric, numeric, numeric, timestamptz, text, boolean
) to anon, authenticated;

-- Reviewer line status now means "this checker entered a value", never
-- "the value has reached the hidden WMS expected quantity".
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
           coalesce(l.packed_qty, 0) > 0
             or l.damage_qty > 0
             or l.nf_qty > 0,
           case when lower(l.pick_status) = 'closed' then 'Closed' else 'Open' end
    from public.lines l
    left join public.items i on i.item = l.item
    where l.work_id = p_work_id
    order by l.line_no;
end
$$;

revoke all on function public.app_get_order_lines(text, text)
  from public, anon, authenticated;
grant execute on function public.app_get_order_lines(text, text)
  to anon, authenticated;

notify pgrst, 'reload schema';
