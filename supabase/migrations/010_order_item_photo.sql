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
