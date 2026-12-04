// Mini App ochilganda mijoz ma'lumotlari (til, ism, telefon, registratsiya holati)
// { initData }               -> profilni qaytaradi
// { initData, lang: "ru" }   -> tilni o'zgartiradi
import { adminDb, asLang, cors, json, LANGS, verifyInitData } from "../_shared/common.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const body = await req.json().catch(() => ({}));
  const user = await verifyInitData(body.initData);
  if (!user) return json({ error: "unauthorized" }, 401);

  const db = adminDb();
  if (body.lang && LANGS.includes(body.lang)) {
    await db.from("customers").update({ lang: asLang(body.lang), updated_at: new Date().toISOString() }).eq("tg_id", user.id);
  }
  const { data } = await db.from("customers").select("lang, name, phone, step").eq("tg_id", user.id).maybeSingle();

  return json({
    registered: data?.step === "done",
    lang: data?.lang ?? null,
    name: data?.name ?? null,
    phone: data?.phone ?? null,
  });
});
