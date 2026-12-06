// Xabar tarqatish: admin paneldan barcha ro'yxatdan o'tgan mijozlarga (rasm + "Do'konni ochish" tugmasi)
//  { action: "test",   broadcast_id }  -> admin guruhiga (ADMIN_CHAT_ID) 3 tildagi namunalar
//  { action: "send",   broadcast_id }  -> keyingi qism (~150 ta) mijozga yuboradi; admin panel tugaguncha qayta chaqiradi
//  { action: "cancel", broadcast_id }  -> to'xtatadi
import { ADMIN_CHAT_ID, adminDb, asLang, BOT_TOKEN, cors, esc, json, type Lang, requireAdmin, t, webAppUrl } from "../_shared/common.ts";

const BATCH = 150;          // bitta chaqiruvda nechta mijoz
const DELAY_MS = 40;        // ~25 xabar/sekund (Telegram cheklovi ~30/s)
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

type B = { id: number; text_uz: string; text_ru: string | null; text_en: string | null; image_url: string | null;
  with_button: boolean; langs: string[] | null; status: string; total: number; sent: number; failed: number; blocked: number; last_tg_id: number };

function textFor(b: B, lang: Lang) {
  return (lang === "ru" && b.text_ru) || (lang === "en" && b.text_en) || b.text_uz;
}

// Bitta xabar yuborish. Natija: "ok" | "blocked" | "fail"
async function deliver(chatId: number | string, b: B, lang: Lang, prefix = ""): Promise<"ok" | "blocked" | "fail"> {
  const text = prefix + esc(textFor(b, lang));
  const markup = b.with_button && webAppUrl(lang)
    ? { inline_keyboard: [[{ text: t(lang, "open_shop"), web_app: { url: webAppUrl(lang) } }]] }
    : undefined;
  const method = b.image_url ? "sendPhoto" : "sendMessage";
  const body: Record<string, unknown> = b.image_url
    ? { chat_id: chatId, photo: b.image_url, caption: text, parse_mode: "HTML", reply_markup: markup }
    : { chat_id: chatId, text, parse_mode: "HTML", disable_web_page_preview: true, reply_markup: markup };

  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      const r = await fetch(`https://api.telegram.org/bot${BOT_TOKEN}/${method}`, {
        method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
      });
      const d = await r.json();
      if (d.ok) return "ok";
      if (d.error_code === 429) { await sleep(((d.parameters?.retry_after ?? 1) + 0.5) * 1000); continue; }
      if (d.error_code === 403 || /chat not found|user is deactivated/i.test(d.description ?? "")) return "blocked";
      console.error("broadcast", chatId, d);
      return "fail";
    } catch (e) {
      console.error("broadcast net", e);
      await sleep(500);
    }
  }
  return "fail";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  if (!(await requireAdmin(req))) return json({ error: "Ruxsat yo'q" }, 403);

  const { action, broadcast_id } = await req.json().catch(() => ({}));
  const db = adminDb();
  const { data: b } = await db.from("broadcasts").select("*").eq("id", broadcast_id).maybeSingle();
  if (!b) return json({ error: "Xabar topilmadi" }, 404);

  // ---- Sinov: admin guruhiga ----
  if (action === "test") {
    if (!ADMIN_CHAT_ID) return json({ error: "ADMIN_CHAT_ID sozlanmagan" }, 400);
    const langs: Lang[] = ["uz", ...(b.text_ru ? ["ru" as Lang] : []), ...(b.text_en ? ["en" as Lang] : [])];
    for (const l of langs) {
      const res = await deliver(ADMIN_CHAT_ID, b, l, `🧪 <i>SINOV · ${l.toUpperCase()}</i>\n\n`);
      if (res !== "ok") return json({ error: "Guruhga yuborib bo'lmadi (rasm havolasi yoki bot huquqini tekshiring)" }, 400);
    }
    return json({ ok: true });
  }

  if (action === "cancel") {
    await db.from("broadcasts").update({ status: "cancelled", finished_at: new Date().toISOString() }).eq("id", b.id);
    return json({ ok: true, status: "cancelled" });
  }

  if (action !== "send") return json({ error: "Noma'lum amal" }, 400);
  if (b.status === "done" || b.status === "cancelled") return json({ ok: true, done: true, ...pick(b) });

  // Qabul qiluvchilar: ro'yxatdan o'tgan, botni bloklamagan, kerakli tildagi mijozlar
  const base = () => {
    let q = db.from("customers").select("tg_id, lang", { count: "exact" }).eq("step", "done").eq("blocked", false);
    if (b.langs && b.langs.length) q = q.in("lang", b.langs);
    return q;
  };

  if (b.status === "draft") {
    const { count } = await base().limit(1);
    b.total = count ?? 0;
    b.status = "sending";
    await db.from("broadcasts").update({ status: "sending", total: b.total }).eq("id", b.id);
  }

  const { data: batch, error } = await base().gt("tg_id", b.last_tg_id).order("tg_id").limit(BATCH);
  if (error) return json({ error: error.message }, 500);

  let { sent, failed, blocked, last_tg_id } = b;
  const blockedIds: number[] = [];
  const started = Date.now();
  for (const c of batch ?? []) {
    // xavfsizlik uchun: bitta chaqiruv 100 soniyadan oshmasin
    if (Date.now() - started > 100_000) break;
    const res = await deliver(c.tg_id, b, asLang(c.lang));
    if (res === "ok") sent++;
    else if (res === "blocked") { blocked++; blockedIds.push(c.tg_id); }
    else failed++;
    last_tg_id = c.tg_id;
    await sleep(DELAY_MS);
  }
  if (blockedIds.length) await db.from("customers").update({ blocked: true }).in("tg_id", blockedIds);

  // Bekor qilinganmi (boshqa oynadan)?
  const { data: now } = await db.from("broadcasts").select("status").eq("id", b.id).single();
  const processedAll = (batch?.length ?? 0) < BATCH && last_tg_id === (batch?.at(-1)?.tg_id ?? last_tg_id);
  const done = now?.status === "cancelled" || processedAll;
  const upd: Record<string, unknown> = { sent, failed, blocked, last_tg_id };
  if (done && now?.status !== "cancelled") { upd.status = "done"; upd.finished_at = new Date().toISOString(); }
  await db.from("broadcasts").update(upd).eq("id", b.id);

  return json({ ok: true, done, status: done ? (now?.status === "cancelled" ? "cancelled" : "done") : "sending", total: b.total, sent, failed, blocked });
});

function pick(b: B) {
  return { status: b.status, total: b.total, sent: b.sent, failed: b.failed, blocked: b.blocked };
}
