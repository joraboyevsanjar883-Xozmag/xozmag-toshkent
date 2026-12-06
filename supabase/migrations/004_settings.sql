-- =============================================================
-- 004: Do'kon sozlamalari (admin paneldan o'zgartiriladi)
--      + yetkazib berish narxi va minimal buyurtma serverda hisoblanadi
-- Supabase > SQL Editor da Run qiling.
-- =============================================================

create table if not exists public.settings (
  id            int primary key default 1 check (id = 1),   -- faqat bitta qator
  support_tg    text,                     -- texnik yordam Telegram username (@siz)
  phone         text,
  work_hours    jsonb,                    -- {"uz": "...", "ru": "...", "en": "..."}
  delivery_fee  numeric(14,0) not null default 0,
  delivery_note jsonb,                    -- yetkazib berish hududi / izoh
  payment_info  jsonb,
  min_order     numeric(14,0) not null default 0,
  address       jsonb,                    -- bo'sh bo'lsa "Olib ketish" ko'rinmaydi
  map_url       text,
  updated_at    timestamptz default now()
);

alter table public.settings enable row level security;
drop policy if exists "public read settings" on public.settings;
create policy "public read settings" on public.settings for select using (true);
drop policy if exists "admin write settings" on public.settings;
create policy "admin write settings" on public.settings for all using (public.is_admin()) with check (public.is_admin());
grant select on public.settings to anon, authenticated;
grant insert, update on public.settings to authenticated;
grant all on public.settings to service_role;

insert into public.settings (id, work_hours, delivery_fee, delivery_note, payment_info, min_order)
values (1,
  '{"uz":"Har kuni 08:00 – 22:00","ru":"Ежедневно 08:00 – 22:00","en":"Daily 8:00 AM – 10:00 PM"}',
  40000,
  '{"uz":"Faqat Toshkent shahri bo''ylab","ru":"Только по городу Ташкент","en":"Tashkent city only"}',
  '{"uz":"Istalgan usulda — operator siz bilan bog''langanda kelishiladi","ru":"Любым способом — согласуется с оператором при звонке","en":"Any method — agreed with the operator when they contact you"}',
  50000)
on conflict (id) do nothing;

-- Buyurtmada mahsulotlar summasi va yetkazib berish narxi alohida saqlanadi
alter table public.orders add column if not exists subtotal numeric(14,0);
alter table public.orders add column if not exists delivery_fee numeric(14,0) not null default 0;

-- Buyurtma berish: narx bazadan, yetkazib berish narxi va minimal summa sozlamalardan
create or replace function public.place_order(p_user jsonb, p_customer jsonb, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_order_id bigint;
  v_sub      numeric := 0;
  v_fee      numeric := 0;
  v_item     jsonb;
  v_prod     public.products%rowtype;
  v_qty      int;
  v_set      public.settings%rowtype;
  v_type     text := coalesce(p_customer->>'delivery_type', 'delivery');
begin
  if jsonb_array_length(coalesce(p_items, '[]'::jsonb)) = 0 then
    raise exception 'EMPTY_CART';
  end if;
  select * into v_set from public.settings where id = 1;

  insert into public.orders (tg_user_id, tg_username, customer_name, phone, delivery_type, address, comment)
  values (
    (p_user->>'id')::bigint,
    p_user->>'username',
    left(coalesce(p_customer->>'name', ''), 100),
    left(coalesce(p_customer->>'phone', ''), 30),
    v_type,
    left(p_customer->>'address', 300),
    left(p_customer->>'comment', 500)
  ) returning id into v_order_id;

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_qty := (v_item->>'qty')::int;
    if v_qty is null or v_qty < 1 or v_qty > 999 then
      raise exception 'BAD_QTY';
    end if;

    select * into v_prod from public.products
      where id = (v_item->>'product_id')::bigint and is_active
      for update;
    if not found then
      raise exception 'PRODUCT_NOT_FOUND:%', v_item->>'product_id';
    end if;

    if v_prod.stock is not null then
      if v_prod.stock < v_qty then
        raise exception 'OUT_OF_STOCK:%', v_prod.name;
      end if;
      update public.products set stock = stock - v_qty where id = v_prod.id;
    end if;

    insert into public.order_items (order_id, product_id, name, price, unit, qty)
    values (v_order_id, v_prod.id, v_prod.name, v_prod.price, v_prod.unit, v_qty);

    v_sub := v_sub + v_prod.price * v_qty;
  end loop;

  if coalesce(v_set.min_order, 0) > 0 and v_sub < v_set.min_order then
    raise exception 'MIN_ORDER:%', v_set.min_order;
  end if;
  if v_type = 'delivery' then
    v_fee := coalesce(v_set.delivery_fee, 0);
  end if;

  update public.orders set subtotal = v_sub, delivery_fee = v_fee, total = v_sub + v_fee where id = v_order_id;
  return jsonb_build_object('order_id', v_order_id, 'total', v_sub + v_fee, 'subtotal', v_sub, 'delivery_fee', v_fee);
end $$;

revoke all on function public.place_order(jsonb, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.place_order(jsonb, jsonb, jsonb) to service_role;
