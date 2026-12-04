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
