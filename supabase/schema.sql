-- =============================================================
-- Xozmag Toshkent — Supabase baza sxemasi
-- Supabase > SQL Editor ga to'liq nusxalab, "Run" bosing.
-- =============================================================

-- ---------- Jadvallar ----------
create table if not exists public.categories (
  id          bigserial primary key,
  name        text not null,
  icon        text default '📦',
  sort        int  default 0,
  created_at  timestamptz default now()
);

create table if not exists public.products (
  id           bigserial primary key,
  category_id  bigint references public.categories(id) on delete set null,
  name         text not null,
  description  text default '',
  price        numeric(14,0) not null check (price >= 0),   -- so'mda
  old_price    numeric(14,0),                               -- chegirmadan oldingi narx (ixtiyoriy)
  unit         text default 'dona',                         -- dona, kg, metr, litr, paket ...
  stock        int,                                         -- null = cheklanmagan
  image_url    text,
  is_active    boolean default true,
  created_at   timestamptz default now()
);
create index if not exists products_category_idx on public.products(category_id);

create table if not exists public.orders (
  id             bigserial primary key,
  tg_user_id     bigint not null,
  tg_username    text,
  customer_name  text not null,
  phone          text not null,
  delivery_type  text not null default 'delivery' check (delivery_type in ('delivery','pickup')),
  address        text,
  comment        text,
  total          numeric(14,0) not null default 0,
  status         text not null default 'new'
                 check (status in ('new','confirmed','delivering','done','cancelled')),
  created_at     timestamptz default now()
);
create index if not exists orders_user_idx on public.orders(tg_user_id);

create table if not exists public.order_items (
  id          bigserial primary key,
  order_id    bigint not null references public.orders(id) on delete cascade,
  product_id  bigint references public.products(id) on delete set null,
  name        text not null,
  price       numeric(14,0) not null,
  unit        text,
  qty         int not null check (qty > 0)
);

-- Admin panelga kira oladigan foydalanuvchilar
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

-- ---------- Yordamchi funksiya ----------
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

-- ---------- Row Level Security ----------
alter table public.categories  enable row level security;
alter table public.products    enable row level security;
alter table public.orders      enable row level security;
alter table public.order_items enable row level security;
alter table public.admins      enable row level security;

-- Hamma kategoriyalarni va faol mahsulotlarni ko'ra oladi
drop policy if exists "public read categories" on public.categories;
create policy "public read categories" on public.categories for select using (true);

drop policy if exists "public read products" on public.products;
create policy "public read products" on public.products for select using (is_active or public.is_admin());

-- Faqat adminlar o'zgartiradi
drop policy if exists "admin write categories" on public.categories;
create policy "admin write categories" on public.categories for all
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "admin write products" on public.products;
create policy "admin write products" on public.products for all
  using (public.is_admin()) with check (public.is_admin());

-- Buyurtmalarni faqat adminlar ko'radi/o'zgartiradi.
-- Mijozlar buyurtmani Edge Function orqali beradi (u service_role bilan ishlaydi).
drop policy if exists "admin orders" on public.orders;
create policy "admin orders" on public.orders for all
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "admin order_items" on public.order_items;
create policy "admin order_items" on public.order_items for all
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "admin self read" on public.admins;
create policy "admin self read" on public.admins for select using (user_id = auth.uid());

-- ---------- Buyurtma berish (atomar: narxni bazadan oladi, qoldiqni kamaytiradi) ----------
create or replace function public.place_order(p_user jsonb, p_customer jsonb, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_order_id bigint;
  v_total    numeric := 0;
  v_item     jsonb;
  v_prod     public.products%rowtype;
  v_qty      int;
begin
  if jsonb_array_length(coalesce(p_items, '[]'::jsonb)) = 0 then
    raise exception 'EMPTY_CART';
  end if;

  insert into public.orders (tg_user_id, tg_username, customer_name, phone, delivery_type, address, comment)
  values (
    (p_user->>'id')::bigint,
    p_user->>'username',
    left(coalesce(p_customer->>'name', ''), 100),
    left(coalesce(p_customer->>'phone', ''), 30),
    coalesce(p_customer->>'delivery_type', 'delivery'),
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

    v_total := v_total + v_prod.price * v_qty;
  end loop;

  update public.orders set total = v_total where id = v_order_id;
  return jsonb_build_object('order_id', v_order_id, 'total', v_total);
end $$;

revoke all on function public.place_order(jsonb, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.place_order(jsonb, jsonb, jsonb) to service_role;

-- Bekor qilingan buyurtma qoldiqni qaytaradi
create or replace function public.restock_on_cancel()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'cancelled' and old.status <> 'cancelled' then
    update public.products p set stock = p.stock + oi.qty
      from public.order_items oi
      where oi.order_id = new.id and oi.product_id = p.id and p.stock is not null;
  end if;
  return new;
end $$;

drop trigger if exists orders_restock on public.orders;
create trigger orders_restock after update of status on public.orders
  for each row execute function public.restock_on_cancel();

-- ---------- Rasmlar uchun Storage ----------
insert into storage.buckets (id, name, public)
values ('products', 'products', true)
on conflict (id) do nothing;

drop policy if exists "public read product images" on storage.objects;
create policy "public read product images" on storage.objects for select
  using (bucket_id = 'products');

drop policy if exists "admin upload product images" on storage.objects;
create policy "admin upload product images" on storage.objects for insert
  with check (bucket_id = 'products' and public.is_admin());

drop policy if exists "admin update product images" on storage.objects;
create policy "admin update product images" on storage.objects for update
  using (bucket_id = 'products' and public.is_admin());

drop policy if exists "admin delete product images" on storage.objects;
create policy "admin delete product images" on storage.objects for delete
  using (bucket_id = 'products' and public.is_admin());

-- ---------- Boshlang'ich kategoriyalar (xohlasangiz o'zgartiring) ----------
insert into public.categories (name, icon, sort)
select * from (values
  ('Oshxona buyumlari', '🍳', 1),
  ('Tozalash vositalari', '🧽', 2),
  ('Asboblar', '🔧', 3),
  ('Elektr mollari', '💡', 4),
  ('Santexnika', '🚿', 5),
  ('Bog'' va hovli', '🌿', 6)
) as v(name, icon, sort)
where not exists (select 1 from public.categories);


-- =============================================================
-- 002: Mijozlar ro'yxati (bot orqali registratsiya) va 3 til
-- Agar schema.sql ni ALLAQACHON ishga tushirgan bo'lsangiz — faqat shu faylni
-- SQL Editor da Run qiling. Yangi o'rnatishda schema.sql ichida bor.
-- =============================================================

create table if not exists public.customers (
  tg_id       bigint primary key,
  username    text,
  lang        text not null default 'uz' check (lang in ('uz','ru','en')),
  name        text,
  phone       text,
  step        text not null default 'lang',   -- lang -> name -> phone -> done
  created_at  timestamptz default now(),
  updated_at  timestamptz default now()
);

alter table public.customers enable row level security;
drop policy if exists "admin customers" on public.customers;
create policy "admin customers" on public.customers for select using (public.is_admin());

-- Mahsulot va kategoriya nomlari uchun rus va ingliz tillari (ixtiyoriy; bo'sh bo'lsa o'zbekchasi ko'rinadi)
alter table public.categories add column if not exists name_ru text;
alter table public.categories add column if not exists name_en text;
alter table public.products   add column if not exists name_ru text;
alter table public.products   add column if not exists name_en text;
alter table public.products   add column if not exists description_ru text;
alter table public.products   add column if not exists description_en text;


-- =============================================================
-- API ruxsatlari ("Grant API access to new tables" o'chirilgan bo'lsa ham ishlashi uchun)
-- Qaysi qatorlarni ko'rish mumkinligini baribir yuqoridagi RLS qoidalari belgilaydi.
-- =============================================================
grant usage on schema public to anon, authenticated, service_role;
grant select on public.categories, public.products to anon, authenticated;
grant insert, update, delete on public.categories, public.products to authenticated;
grant select, update on public.orders to authenticated;
grant select on public.order_items, public.customers, public.admins to authenticated;
grant all on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant execute on function public.is_admin() to anon, authenticated, service_role;


-- =============================================================
-- 003: Bannerlar (aksiya/reklama) va mahsulot uchun bir nechta rasm
-- Supabase > SQL Editor da Run qiling.
-- =============================================================

-- Mahsulotga qo'shimcha rasmlar (birinchi rasm baribir image_url da turadi)
alter table public.products add column if not exists images text[] default '{}';

create table if not exists public.banners (
  id           bigserial primary key,
  title        text,
  title_ru     text,
  title_en     text,
  subtitle     text,
  subtitle_ru  text,
  subtitle_en  text,
  image_url    text,
  bg_color     text default '#5b3cf5',
  category_id  bigint references public.categories(id) on delete set null,  -- bosilganda shu kategoriya ochiladi
  sort         int default 0,
  is_active    boolean default true,
  created_at   timestamptz default now()
);

alter table public.banners enable row level security;
drop policy if exists "public read banners" on public.banners;
create policy "public read banners" on public.banners for select using (is_active or public.is_admin());
drop policy if exists "admin write banners" on public.banners;
create policy "admin write banners" on public.banners for all using (public.is_admin()) with check (public.is_admin());

grant select on public.banners to anon, authenticated;
grant insert, update, delete on public.banners to authenticated;
grant all on public.banners to service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;

-- Boshlang'ich banner (keyin admin panelda o'zgartirasiz)
insert into public.banners (title, title_ru, title_en, subtitle, subtitle_ru, subtitle_en, bg_color, sort)
select 'Uy uchun hamma narsa', 'Всё для дома', 'Everything for home',
       'Tez yetkazib berish Toshkent bo''ylab', 'Быстрая доставка по Ташкенту', 'Fast delivery across Tashkent',
       '#5b3cf5', 1
where not exists (select 1 from public.banners);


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


-- =============================================================
-- 005: Mijoz joylashuvi (lokatsiya) buyurtmada saqlanadi
-- 004_settings.sql dan KEYIN Run qiling.
-- =============================================================

alter table public.orders add column if not exists lat double precision;
alter table public.orders add column if not exists lng double precision;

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

  -- joylashuv: faqat to'g'ri koordinatalar qabul qilinadi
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
  return jsonb_build_object('order_id', v_order_id, 'total', v_sub + v_fee, 'subtotal', v_sub, 'delivery_fee', v_fee,
                            'lat', v_lat, 'lng', v_lng);
end $$;

revoke all on function public.place_order(jsonb, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.place_order(jsonb, jsonb, jsonb) to service_role;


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


-- =============================================================
-- 009: Buyurtmalarni o'chirish (tozalash) — faqat adminlar
-- Supabase > SQL Editor da Run qiling. Qayta ishga tushirish xavfsiz.
--
-- Qoldiq qoidasi:
--  * Yangi / Tasdiqlangan / Yo'lda buyurtmalar o'chirilsa — mahsulotlar omborga qaytadi
--    (ular hali do'kondan chiqmagan).
--  * Bekor qilinganlar — qoldiq allaqachon qaytarilgan, hech narsa o'zgarmaydi.
--  * Yetkazilganlar — mahsulot sotilgan, qaytmaydi. Faqat p_restock_done = true
--    bo'lsa qaytadi (test buyurtmalar uchun).
-- =============================================================
create or replace function public.admin_delete_orders(
  p_ids          bigint[]    default null,   -- aniq buyurtmalar (null = hammasi)
  p_statuses     text[]      default null,   -- faqat shu holatdagilar (null = hammasi)
  p_before       timestamptz default null,   -- faqat shu vaqtdan oldingilar
  p_restock_done boolean     default false
) returns int
language plpgsql security definer set search_path = public as $$
declare
  v_ids     bigint[];
  v_restock bigint[];
  v_n       int;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN';
  end if;

  select coalesce(array_agg(id), '{}'),
         coalesce(array_agg(id) filter (where status in ('new','confirmed','delivering')
                                         or (p_restock_done and status = 'done')), '{}')
    into v_ids, v_restock
    from public.orders
   where (p_ids is null or id = any(p_ids))
     and (p_statuses is null or status = any(p_statuses))
     and (p_before is null or created_at < p_before);

  if cardinality(v_ids) = 0 then return 0; end if;

  update public.product_variants v set stock = v.stock + s.q
    from (select variant_id, sum(qty) q from public.order_items
           where order_id = any(v_restock) and variant_id is not null group by variant_id) s
   where v.id = s.variant_id and v.stock is not null;

  update public.products p set stock = p.stock + s.q
    from (select product_id, sum(qty) q from public.order_items
           where order_id = any(v_restock) and variant_id is null and product_id is not null group by product_id) s
   where p.id = s.product_id and p.stock is not null;

  delete from public.orders where id = any(v_ids);   -- order_items cascade bilan o'chadi
  get diagnostics v_n = row_count;
  return v_n;
end $$;

revoke all on function public.admin_delete_orders(bigint[], text[], timestamptz, boolean) from public, anon;
grant execute on function public.admin_delete_orders(bigint[], text[], timestamptz, boolean) to authenticated;


-- =============================================================
-- 010: Buyurtmadagi har bir tovarning rasmi va kodi saqlanadi
--      (mahsulot keyin o'zgarsa yoki o'chirilsa ham nima buyurtma qilingani ko'rinadi)
-- Supabase > SQL Editor da Run qiling. Qayta ishga tushirish xavfsiz.
-- =============================================================

alter table public.order_items add column if not exists image_url text;
alter table public.order_items add column if not exists code text;

create or replace function public.fill_order_item()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- Kod mahsulot raqamidan yasaladi: 7 -> X007 (admin.html va index.html dagi pcode bilan bir xil)
  if new.product_id is not null then
    new.code := 'X' || lpad(new.product_id::text, greatest(3, length(new.product_id::text)), '0');
  end if;
  -- Avval tanlangan turning rasmi, bo'lmasa mahsulotning asosiy rasmi
  new.image_url := coalesce(
    (select nullif(image_url, '') from public.product_variants where id = new.variant_id),
    (select nullif(image_url, '') from public.products where id = new.product_id)
  );
  return new;
end $$;

drop trigger if exists order_items_fill on public.order_items;
create trigger order_items_fill before insert on public.order_items
  for each row execute function public.fill_order_item();

revoke all on function public.fill_order_item() from public, anon, authenticated;

-- =============================================================
-- 012: Olingan narx (cost_price) faqat adminga ko'rinadi
--      Mini App tovarlarni "anon" sifatida o'qiydi, unda cost_price allaqachon yopiq (006, 007).
--      Lekin email bilan ro'yxatdan o'tgan begona odam ("authenticated") uni o'qiy olardi.
--      Endi ochiq o'qish faqat anon uchun; admin "admin write ..." qoidasi orqali hammasini ko'radi.
-- Qayta ishga tushirish xavfsiz.
-- =============================================================

drop policy if exists "public read products" on public.products;
create policy "public read products" on public.products for select to anon using (is_active);

drop policy if exists "public read variants" on public.product_variants;
create policy "public read variants" on public.product_variants for select to anon using (is_active);

-- 013: yetkazib berish narxi oralig'i (masalan 20 000 – 40 000 so'm).
-- delivery_max > 0 bo'lsa mijozga oraliq ko'rinadi va jami summaga qo'shilmaydi (delivery_fee = 0),
-- aniq narxni operator mijoz bilan gaplashganda km ga qarab aytadi.
alter table public.settings add column if not exists delivery_min numeric(14,0) not null default 0;
alter table public.settings add column if not exists delivery_max numeric(14,0) not null default 0;
