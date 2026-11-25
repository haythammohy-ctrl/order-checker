-- Add public product image URLs and expose them to the item card.
-- Run after migration_items.sql, migration_v2.sql, and migration_v4.sql.

alter table public.items
  add column if not exists image_url text not null default '';

drop function if exists public.app_get_order_lines(text, text);
create function public.app_get_order_lines(p_pin text, p_work_id text)
returns table(
  line_no int, item text, description text, image_url text, barcodes text[],
  counted numeric, damage numeric, not_found numeric,
  reviewed boolean, has_pick boolean)
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if public._checker_id(p_pin) is null then
    raise exception 'invalid pin' using errcode = '28000';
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
revoke execute on function public.app_get_order_lines(text, text)
  from public, anon, authenticated;
grant execute on function public.app_get_order_lines(text, text)
  to anon, authenticated;

drop function if exists public.import_items(jsonb);
create or replace function public.import_items(p_pin text, p_rows jsonb)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  r jsonb;
  item_code text;
  image_link text;
  n int := 0;
begin
  if public._admin_id(p_pin) is null then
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
      insert into public.item_barcodes(barcode, raw, item)
      values (r->>'barcode', coalesce(r->>'raw', r->>'barcode'), item_code)
      on conflict (barcode) do update
        set raw = excluded.raw, item = excluded.item;
    end if;
    n := n + 1;
  end loop;
  return n;
end
$$;
revoke execute on function public.import_items(text, jsonb)
  from public, anon, authenticated;
grant execute on function public.import_items(text, jsonb)
  to anon, authenticated;

-- Ask PostgREST to refresh RPC signatures immediately after the migration.
notify pgrst, 'reload schema';
