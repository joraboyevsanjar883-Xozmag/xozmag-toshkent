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
