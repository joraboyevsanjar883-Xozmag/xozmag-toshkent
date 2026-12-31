// Mijoz buyurtma beradi: initData tekshiriladi, narx bazadan olinadi, adminga xabar ketadi
import { ADMIN_CHAT_ID, adminDb, asLang, cors, esc, json, sendMessage, SHOP_NAME, som, t, tgApi, verifyInitData } from "../_shared/common.ts";

const ERR: Record<string, string> = {
  EMPTY_CART: "Savat bo'sh",
  BAD_QTY: "Miqdor noto'g'ri",
  PRODUCT_NOT_FOUND: "Mahsulotlardan biri topilmadi yoki sotuvdan olingan",
  OUT_OF_STOCK: "Omborda yetarli emas",
  MIN_ORDER: "Minimal buyurtma summasi",
  VARIANT_REQUIRED: "Mahsulot turini tanlang",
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
  // Joylashuv (ixtiyoriy): faqat to'g'ri koordinatalar
  const lat = Number(c.lat), lng = Number(c.lng);
  const hasLoc = Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0);
  if (c.delivery_type !== "pickup" && !String(c.address ?? "").trim() && !hasLoc) {
    return json({ error: "Manzilni kiriting yoki joylashuvni yuboring" }, 400);
  }

  const items = (Array.isArray(body.items) ? body.items : [])
    .slice(0, 100)
    .map((i: any) => ({
      product_id: Number(i.product_id),
      variant_id: i.variant_id != null && i.variant_id !== "" ? Number(i.variant_id) : null,
      qty: Math.floor(Number(i.qty)),
    }));

  const db = adminDb();
  const { data, error } = await db.rpc("place_order", {
    p_user: { id: user.id, username: user.username ?? null },
    p_customer: { ...c, phone, delivery_type: c.delivery_type === "pickup" ? "pickup" : "delivery",
      lat: hasLoc ? lat : null, lng: hasLoc ? lng : null },
    p_items: items,
  });

  if (error) {
    const [code, extra] = String(error.message).split(":");
    const msg = ERR[code] ? ERR[code] + (extra ? `: ${extra}` : "") : "Buyurtmani saqlab bo'lmadi";
    console.error("place_order", error);
    return json({ error: msg }, 400);
  }

  const orderId = data.order_id;
  // Dostavka narxi hali kelishilmagan: jami summaga kirmagani xabarda aytiladi
  const noFee = c.delivery_type !== "pickup" && !Number(data.delivery_fee);
  const { data: rows } = await db.from("order_items").select("*").eq("order_id", orderId).order("id");

  const lines = (rows ?? [])
    .map((r: any, i: number) => `${i + 1}) ${r.code ? `<b>${esc(r.code)}</b> ` : ""}${esc(r.name)} — ${r.qty} ${esc(r.unit ?? "")} × ${som(r.price)}`)
    .join("\n");

  const who = user.username ? `@${esc(user.username)}` : `<a href="tg://user?id=${user.id}">${esc(user.first_name)}</a>`;

  await sendMessage(
    ADMIN_CHAT_ID,
    `🛒 <b>Yangi buyurtma #${orderId}</b>\n\n${lines}\n\n` +
      (Number(data.delivery_fee) ? `🚚 Yetkazib berish: ${som(data.delivery_fee)}\n` : "") +
      `<b>${t("uz", noFee ? "total_nod" : "total")}: ${som(data.total)}</b>\n\n` +
      `👤 ${esc(c.name)} (${who})\n📞 ${esc(phone)}\n` +
      (c.delivery_type === "pickup" ? "🏪 O'zi olib ketadi\n" : (String(c.address ?? "").trim() ? `📍 ${esc(c.address)}\n` : "")) +
      (hasLoc ? `🗺 <a href="https://yandex.uz/maps/?pt=${lng},${lat}&amp;z=17&amp;l=map">Yandex xarita</a> · <a href="https://maps.google.com/?q=${lat},${lng}">Google xarita</a>\n` : "") +
      (c.comment ? `💬 ${esc(c.comment)}` : ""),
  );

  const { data: cust } = await db.from("customers").select("lang").eq("tg_id", user.id).maybeSingle();
  const lang = asLang(cust?.lang);
  // Lokatsiya pini (kuryer uchun qulay: bosilsa navigatsiya ochiladi)
  if (hasLoc && ADMIN_CHAT_ID) {
    await tgApi("sendLocation", { chat_id: ADMIN_CHAT_ID, latitude: lat, longitude: lng });
  }

  await sendMessage(
    user.id,
    t(lang, "order_ok", { shop: esc(SHOP_NAME), id: orderId, total: som(data.total, lang),
      total_label: t(lang, noFee ? "total_nod" : "total"), delivery_note: noFee ? t(lang, "delivery_excl") : "" }),
  );

  return json({ ok: true, order_id: orderId, total: data.total });
});
