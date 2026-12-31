-- 013: yetkazib berish narxi oralig'i (masalan 20 000 – 40 000 so'm).
-- delivery_max > 0 bo'lsa mijozga oraliq ko'rinadi va jami summaga qo'shilmaydi (delivery_fee = 0),
-- aniq narxni operator mijoz bilan gaplashganda km ga qarab aytadi.
alter table public.settings add column if not exists delivery_min numeric(14,0) not null default 0;
alter table public.settings add column if not exists delivery_max numeric(14,0) not null default 0;
