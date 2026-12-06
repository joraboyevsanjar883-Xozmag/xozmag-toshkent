-- =============================================================
-- 006: Moliya — tan narxi, sotuvdagi tan narxi, xarajatlar
-- 005_location.sql dan KEYIN Run qiling.
-- =============================================================

-- Mahsulot tan narxi (faqat adminlar ko'radi)
alter table public.products add column if not exists cost_price numeric(14,0) check (cost_price is null or cost_price >= 0);

-- Mijozlar (anon) tan narxini ko'rmasligi uchun: ustunlar bo'yicha ruxsat.
-- DIQQAT: products jadvaliga yangi ustun qo'shilsa va u Mini App'da kerak bo'lsa, shu ro'yxatga qo'shing.
revoke select on public.products from anon;
grant select (id, category_id, name, name_ru, name_en, description, description_ru, description_en,
              price, old_price, unit, stock, image_url, images, is_active, created_at)
  on public.products to anon;

-- Sotuv paytidagi tan narxi (keyin o'zgartirilsa ham eski foyda to'g'ri qoladi)
alter table public.order_items add column if not exists cost numeric(14,0);

-- Xarajatlar (ijara, ish haqi, reklama ...)
create table if not exists public.expenses (
  id          bigserial primary key,
  spent_at    date not null default current_date,
  category    text not null default 'Boshqa',
  amount      numeric(14,0) not null check (amount >= 0),
  note        text,
  created_at  timestamptz default now()
);
alter table public.expenses enable row level security;
drop policy if exists "admin expenses" on public.expenses;
create policy "admin expenses" on public.expenses for all using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.expenses to authenticated;
grant all on public.expenses to service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;

-- Buyurtma berish: endi har bir qatorga tan narxi ham yoziladi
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

    if v_prod.stock is not null then
      if v_prod.stock < v_qty then
        raise exception 'OUT_OF_STOCK:%', v_prod.name;
      end if;
      update public.products set stock = stock - v_qty where id = v_prod.id;
    end if;

    insert into public.order_items (order_id, product_id, name, price, cost, unit, qty)
    values (v_order_id, v_prod.id, v_prod.name, v_prod.price, v_prod.cost_price, v_prod.unit, v_qty);

    v_sub := v_sub + v_prod.price * v_qty;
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
