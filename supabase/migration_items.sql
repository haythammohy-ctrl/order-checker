-- إضافة وصف الأصناف والباركودات. شغّله مرة واحدة في Supabase > SQL Editor
-- (بعد schema.sql اللي اتشغّل قبل كده).

create table if not exists public.items (
  item        text primary key,
  description text not null default ''
);

-- barcode: متوحّد (من غير مسافات وأصفار في الأول) عشان المطابقة. raw: زي ما هو في الملف.
create table if not exists public.item_barcodes (
  barcode text primary key,
  raw     text not null,
  item    text not null references public.items(item) on delete cascade
);
create index if not exists item_barcodes_item_idx on public.item_barcodes(item);

alter table public.items         enable row level security;
alter table public.item_barcodes enable row level security;

-- سطور الأوردر مع الوصف والباركودات (التطبيق بيستخدم الدالة دي)
create or replace function public.app_get_order_lines(p_pin text, p_work_id text)
returns table(
  work_id text, line_no int, item text, location text,
  requested_qty numeric, pick_status text, picked_qty numeric, packed_qty numeric,
  description text, barcodes text[])
language plpgsql security definer set search_path = public, extensions as $$
begin
  if public._checker_id(p_pin) is null then
    raise exception 'invalid pin' using errcode = '28000';
  end if;
  return query
    select l.work_id, l.line_no, l.item, l.location,
           l.requested_qty, l.pick_status, l.picked_qty, l.packed_qty,
           coalesce(i.description, ''),
           coalesce((select array_agg(b.barcode order by b.barcode)
                     from public.item_barcodes b where b.item = l.item), '{}'::text[])
    from public.lines l
    left join public.items i on i.item = l.item
    where l.work_id = p_work_id
    order by l.line_no;
end $$;

-- رفع الأصناف (service_role بس). كل صف: {item, barcode, raw, description}
create or replace function public.import_items(p_rows jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0;
begin
  for r in select * from jsonb_array_elements(p_rows) loop
    insert into public.items(item, description)
    values (r->>'item', coalesce(r->>'description', ''))
    on conflict (item) do update set description = excluded.description;

    if coalesce(r->>'barcode', '') <> '' then
      insert into public.item_barcodes(barcode, raw, item)
      values (r->>'barcode', coalesce(r->>'raw', r->>'barcode'), r->>'item')
      on conflict (barcode) do update set raw = excluded.raw, item = excluded.item;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

revoke execute on function public.app_get_order_lines(text, text) from public, anon, authenticated;
revoke execute on function public.import_items(jsonb)             from public, anon, authenticated;
grant  execute on function public.app_get_order_lines(text, text) to anon, authenticated;
grant  execute on function public.import_items(jsonb)             to service_role;
