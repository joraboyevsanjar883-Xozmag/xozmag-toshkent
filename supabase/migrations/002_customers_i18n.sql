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
