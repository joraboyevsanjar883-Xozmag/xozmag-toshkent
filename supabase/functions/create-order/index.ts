// Mijoz buyurtma beradi: initData tekshiriladi, narx bazadan olinadi, adminga xabar ketadi
import { ADMIN_CHAT_ID, adminDb, asLang, cors, esc, json, sendMessage, SHOP_NAME, som, t, verifyInitData } from "../_shared/common.ts";

const ERR: Record<string, string> = {
  EMPTY_CART: "Savat bo'sh",
  BAD_QTY: "Miqdor noto'g'ri",
  PRODUCT_NOT_FOUND: "Mahsulotlardan biri topilmadi yoki sotuvdan olingan",
  OUT_OF_STOCK: "Omborda yetarli emas",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  let body: any;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Noto'g'ri so'rov" }, 400);
  }

  const user = await verifyInitData(body.initData);
  if (!user) return json({ error: "Telegram orqali oching (avtorizatsiya xatosi)" }, 401);

  const c = body.customer ?? {};
  const phone = String(c.phone ?? "").replace(/[^\d+]/g, "");
  if (!String(c.name ?? "").trim()) return json({ error: "Ismingizni kiriting" }, 400);
  if (phone.replace(/\D/g, "").length < 9) return json({ error: "Telefon raqam noto'g'ri" }, 400);
  if (c.delivery_type !== "pickup" && !String(c.address ?? "").trim()) {
    return json({ error: "Manzilni kiriting" }, 400);
  }

  const items = (Array.isArray(body.items) ? body.items : [])
    .slice(0, 100)
    .map((i: any) => ({ product_id: Number(i.product_id), qty: Math.floor(Number(i.qty)) }));

  const db = adminDb();
  const { data, error } = await db.rpc("place_order", {
    p_user: { id: user.id, username: user.username ?? null },
    p_customer: { ...c, phone, delivery_type: c.delivery_type === "pickup" ? "pickup" : "delivery" },
    p_items: items,
  });

  if (error) {
    const [code, extra] = String(error.message).split(":");
    const msg = ERR[code] ? ERR[code] + (extra ? `: ${extra}` : "") : "Buyurtmani saqlab bo'lmadi";
    console.error("place_order", error);
    return json({ error: msg }, 400);
  }

  const orderId = data.order_id;
  const { data: rows } = await db.from("order_items").select("name, price, unit, qty").eq("order_id", orderId);

  const lines = (rows ?? [])
    .map((r: any) => `• ${esc(r.name)} — ${r.qty} ${esc(r.unit ?? "")} × ${som(r.price)}`)
    .join("\n");

  const who = user.username ? `@${esc(user.username)}` : `<a href="tg://user?id=${user.id}">${esc(user.first_name)}</a>`;

  await sendMessage(
    ADMIN_CHAT_ID,
    `🛒 <b>Yangi buyurtma #${orderId}</b>\n\n${lines}\n\n` +
      `<b>Jami: ${som(data.total)}</b>\n\n` +
      `👤 ${esc(c.name)} (${who})\n📞 ${esc(phone)}\n` +
      (c.delivery_type === "pickup" ? "🏪 O'zi olib ketadi\n" : `📍 ${esc(c.address)}\n`) +
      (c.comment ? `💬 ${esc(c.comment)}` : ""),
  );

  const { data: cust } = await db.from("customers").select("lang").eq("tg_id", user.id).maybeSingle();
  const lang = asLang(cust?.lang);
  await sendMessage(
    user.id,
    t(lang, "order_ok", { shop: esc(SHOP_NAME), id: orderId, total: som(data.total, lang) }),
  );

  return json({ ok: true, order_id: orderId, total: data.total });
});
