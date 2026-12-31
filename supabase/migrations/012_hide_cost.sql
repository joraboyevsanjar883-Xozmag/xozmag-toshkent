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
