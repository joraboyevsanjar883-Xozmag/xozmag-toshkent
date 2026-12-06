-- =============================================================
-- 007: Mahsulot turlari (variantlar): rang, hid, hajm ...
--      Har bir turning o'z qoldig'i, narxi, tan narxi, rasmi bo'ladi.
-- 006_finance.sql dan KEYIN Run qiling.
-- =============================================================

-- Tur nomi (masalan "Rang", "Hid", "Hajm")
alter table public.products add column if not exists variant_label    text;
alter table public.products add column if not exists variant_label_ru text;
alter table public.products add column if not exists variant_label_en text;

create table if not exists public.product_variants (
  id          bigserial primary key,
  product_id  bigint not null references public.products(id) on delete cascade,
  name        text not null,
  name_ru     text,
  name_en     text,
  price       numeric(14,0) check (price is null or price >= 0),          -- null = mahsulot narxi
  old_price   numeric(14,0),
  cost_price  numeric(14,0) check (cost_price is null or cost_price >= 0), -- null = mahsulot tan narxi
  stock       int check (stock is null or stock >= 0),                     -- null = cheklanmagan
  image_url   text,
  color       text,                                                        -- ixtiyoriy: "#ff0000"
  sort        int default 0,
  is_active   boolean default true,
  created_at  timestamptz default now()
);
create index if not exists product_variants_product_idx on public.product_variants(product_id);

alter table public.product_variants enable row level security;
drop policy if exists "public read variants" on public.product_variants;
create policy "public read variants" on public.product_variants for select using (is_active or public.is_admin());
drop policy if exists "admin write variants" on public.product_variants;
create policy "admin write variants" on public.product_variants for all using (public.is_admin()) with check (public.is_admin());

-- Mijozlar tan narxini ko'rmaydi
revoke all on public.product_variants from anon;
grant select (id, product_id, name, name_ru, name_en, price, old_price, stock, image_url, color, sort, is_active)
  on public.product_variants to anon;
grant select, insert, update, delete on public.product_variants to authenticated;
grant all on public.product_variants to service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;

-- products: yangi ustunlarni anon ham o'qisin (tan narxi hamon yopiq)
grant select (variant_label, variant_label_ru, variant_label_en) on public.products to anon;

-- Buyurtma qatorida qaysi tur sotilgani
alter table public.order_items add column if not exists variant_id   bigint references public.product_variants(id) on delete set null;
alter table public.order_items add column if not exists variant_name text;

-- ---------- Buyurtma berish: turlar bilan ----------
create or replace function public.place_order(p_user jsonb, p_customer jsonb, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_order_id bigint;
  v_sub      numeric := 0;
  v_fee      numeric := 0;
  v_item     jsonb;
  v_prod     public.products%rowtype;
  v_var      public.product_variants%rowtype;
  v_has_var  boolean;
  v_qty      int;
  v_price    numeric;
  v_cost     numeric;
  v_set      public.settings%rowtype;
  v_type     text := coalesce(p_customer->>'delivery_type', 'delivery');
  v_lat      double precision;
  v_lng      double precision;
begin
  if jsonb_array_length(coalesce(p_items, '[]'::jsonb)) = 0 then
    raise exception 'EMPTY_CART';
  end if;
  select * into v_set from public.settings where id = 1;

  if jsonb_typeof(p_customer->'lat') = 'number' and jsonb_typeof(p_customer->'lng') = 'number' then
    v_lat := (p_customer->>'lat')::double precision;
    v_lng := (p_customer->>'lng')::double precision;
    if v_lat not between -90 and 90 or v_lng not between -180 and 180 then
      v_lat := null; v_lng := null;
    end if;
  end if;

  insert into public.orders (tg_user_id, tg_username, customer_name, phone, delivery_type, address, comment, lat, lng)
  values (
    (p_user->>'id')::bigint,
    p_user->>'username',
    left(coalesce(p_customer->>'name', ''), 100),
    left(coalesce(p_customer->>'phone', ''), 30),
    v_type,
    left(p_customer->>'address', 400),
    left(p_customer->>'comment', 500),
    v_lat, v_lng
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

    select exists (select 1 from public.product_variants where product_id = v_prod.id and is_active) into v_has_var;

    if v_has_var then
      -- turi bor mahsulot: tur tanlanishi shart
      if nullif(v_item->>'variant_id', '') is null then
        raise exception 'VARIANT_REQUIRED:%', v_prod.name;
      end if;
      select * into v_var from public.product_variants
        where id = (v_item->>'variant_id')::bigint and product_id = v_prod.id and is_active
        for update;
      if not found then
        raise exception 'PRODUCT_NOT_FOUND:%', v_prod.name;
      end if;
      if v_var.stock is not null then
        if v_var.stock < v_qty then
          raise exception 'OUT_OF_STOCK:%', v_prod.name || ' — ' || v_var.name;
        end if;
        update public.product_variants set stock = stock - v_qty where id = v_var.id;
      end if;
      v_price := coalesce(v_var.price, v_prod.price);
      v_cost  := coalesce(v_var.cost_price, v_prod.cost_price);
      insert into public.order_items (order_id, product_id, variant_id, variant_name, name, price, cost, unit, qty)
      values (v_order_id, v_prod.id, v_var.id, v_var.name, v_prod.name || ' — ' || v_var.name, v_price, v_cost, v_prod.unit, v_qty);
    else
      if v_prod.stock is not null then
        if v_prod.stock < v_qty then
          raise exception 'OUT_OF_STOCK:%', v_prod.name;
        end if;
        update public.products set stock = stock - v_qty where id = v_prod.id;
      end if;
      v_price := v_prod.price;
      v_cost  := v_prod.cost_price;
      insert into public.order_items (order_id, product_id, name, price, cost, unit, qty)
      values (v_order_id, v_prod.id, v_prod.name, v_price, v_cost, v_prod.unit, v_qty);
    end if;

    v_sub := v_sub + v_price * v_qty;
  end loop;

  if coalesce(v_set.min_order, 0) > 0 and v_sub < v_set.min_order then
    raise exception 'MIN_ORDER:%', v_set.min_order;
  end if;
  if v_type = 'delivery' then
    v_fee := coalesce(v_set.delivery_fee, 0);
  end if;

  update public.orders set subtotal = v_sub, delivery_fee = v_fee, total = v_sub + v_fee where id = v_order_id;
  return jsonb_build_object('order_id', v_order_id, 'total', v_sub + v_fee, 'subtotal', v_sub, 'delivery_fee', v_fee,
                            'lat', v_lat, 'lng', v_lng);
end $$;

revoke all on function public.place_order(jsonb, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.place_order(jsonb, jsonb, jsonb) to service_role;

-- ---------- Bekor qilinganda qoldiq o'z turiga qaytadi ----------
create or replace function public.restock_on_cancel()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'cancelled' and old.status <> 'cancelled' then
    update public.product_variants v set stock = v.stock + oi.qty
      from public.order_items oi
      where oi.order_id = new.id and oi.variant_id = v.id and v.stock is not null;
    update public.products p set stock = p.stock + oi.qty
      from public.order_items oi
      where oi.order_id = new.id and oi.variant_id is null and oi.product_id = p.id and p.stock is not null;
  end if;
  return new;
end $$;
