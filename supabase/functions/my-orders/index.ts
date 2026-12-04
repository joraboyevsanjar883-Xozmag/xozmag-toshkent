// Mijozning o'z buyurtmalari tarixi
import { adminDb, cors, json, verifyInitData } from "../_shared/common.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const body = await req.json().catch(() => ({}));
  const user = await verifyInitData(body.initData);
  if (!user) return json({ error: "Telegram orqali oching" }, 401);

  const { data, error } = await adminDb()
    .from("orders")
    .select("id, total, status, delivery_type, address, created_at, order_items(name, price, unit, qty)")
    .eq("tg_user_id", user.id)
    .order("created_at", { ascending: false })
    .limit(30);

  if (error) return json({ error: "Yuklab bo'lmadi" }, 500);
  return json({ orders: data });
});
