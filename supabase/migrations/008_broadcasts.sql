-- =============================================================
-- 008: Xabar tarqatish (aksiya, yangi mahsulot) — bot orqali barcha mijozlarga
-- 007_variants.sql dan KEYIN Run qiling.
-- =============================================================

-- Botni bloklagan mijozlar keyingi tarqatishlarda o'tkazib yuboriladi
alter table public.customers add column if not exists blocked boolean not null default false;

create table if not exists public.broadcasts (
  id           bigserial primary key,
  created_at   timestamptz default now(),
  created_by   uuid,
  text_uz      text not null,
  text_ru      text,
  text_en      text,
  image_url    text,
  with_button  boolean not null default true,
  langs        text[],                          -- null = barcha tillar
  status       text not null default 'draft' check (status in ('draft','sending','done','cancelled')),
  total        int not null default 0,
  sent         int not null default 0,
  failed       int not null default 0,
  blocked      int not null default 0,
  last_tg_id   bigint not null default 0,       -- qayerda to'xtagani (davom ettirish uchun)
  finished_at  timestamptz
);

alter table public.broadcasts enable row level security;
drop policy if exists "admin broadcasts" on public.broadcasts;
create policy "admin broadcasts" on public.broadcasts for all using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.broadcasts to authenticated;
grant all on public.broadcasts to service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
