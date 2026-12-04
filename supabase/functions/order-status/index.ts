// Admin buyurtma statusini o'zgartiradi va mijozga Telegram'da xabar boradi
import { createClient } from "jsr:@supabase/supabase-js@2";
import { adminDb, asLang, cors, esc, json, sendMessage, SHOP_NAME, STATUS_LABEL, t } from "../_shared/common.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  // Admin panel Supabase Auth sessiya tokenini "x-user-token" sarlavhasida yuboradi
  const token = req.headers.get("x-user-token") ?? "";
  const authClient = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    auth: { persistSession: false },
  });
  const { data: u } = await authClient.auth.getUser(token);
  if (!u?.user) return json({ error: "Kirish talab qilinadi" }, 401);

  const db = adminDb();
  const { data: isAdmin } = await db.from("admins").select("user_id").eq("user_id", u.user.id).maybeSingle();
  if (!isAdmin) return json({ error: "Ruxsat yo'q" }, 403);

  const { order_id, status } = await req.json().catch(() => ({}));
  if (!STATUS_LABEL[status]) return json({ error: "Noto'g'ri status" }, 400);

  const { data: order, error } = await db
    .from("orders")
    .update({ status })
    .eq("id", order_id)
    .select("id, tg_user_id, status")
    .single();
  if (error || !order) return json({ error: "Buyurtma topilmadi" }, 404);

  const { data: cust } = await db.from("customers").select("lang").eq("tg_id", order.tg_user_id).maybeSingle();
  const lang = asLang(cust?.lang);
  await sendMessage(
    order.tg_user_id,
    t(lang, "order_status", { shop: esc(SHOP_NAME), id: order.id, status: t(lang, "st_" + status) }),
  );

  return json({ ok: true });
});
