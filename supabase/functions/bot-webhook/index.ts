// Telegram bot: til tanlash -> ism -> telefon -> "Do'konni ochish" tugmasi
// Buyruqlar: /start, /lang (tilni o'zgartirish), /id (chat ID — admin sozlashi uchun)
import { adminDb, asLang, esc, json, type Lang, sendMessage, SHOP_NAME, t, tgApi, webAppUrl } from "../_shared/common.ts";

const WEBHOOK_SECRET = Deno.env.get("WEBHOOK_SECRET") ?? "";

const LANG_KEYBOARD = {
  inline_keyboard: [[
    { text: "🇺🇿 O'zbekcha", callback_data: "lang:uz" },
    { text: "🇷🇺 Русский", callback_data: "lang:ru" },
    { text: "🇬🇧 English", callback_data: "lang:en" },
  ]],
};
const LANG_PROMPT = "🇺🇿 Tilni tanlang\n🇷🇺 Выберите язык\n🇬🇧 Choose a language";

type Customer = { tg_id: number; lang: Lang; name: string | null; phone: string | null; step: string };

function normalizePhone(raw: string): string | null {
  let d = String(raw).replace(/\D/g, "");
  if (d.length === 9) d = "998" + d;           // 90 123 45 67 -> 998901234567
  if (d.length < 10 || d.length > 15) return null;
  return "+" + d;
}

async function showShop(chatId: number, c: Customer, registeredNow: boolean) {
  const url = webAppUrl(c.lang);
  const text = registeredNow
    ? t(c.lang, "registered", { name: esc(c.name) })
    : t(c.lang, "welcome_back", { name: esc(c.name), shop: esc(SHOP_NAME) });

  if (registeredNow) {
    // "Raqamni yuborish" klaviaturasini yopamiz (inline tugma bilan bitta xabarda yuborib bo'lmaydi)
    const r = await tgApi("sendMessage", { chat_id: chatId, text: "✅", reply_markup: { remove_keyboard: true } });
    if (r?.result) await tgApi("deleteMessage", { chat_id: chatId, message_id: r.result.message_id });
  }
  await sendMessage(chatId, text, {
    reply_markup: url ? { inline_keyboard: [[{ text: t(c.lang, "open_shop"), web_app: { url } }]] } : undefined,
  });
  // Chat pastidagi "menu" tugmasi ham mijoz tilida ochilsin
  if (url) {
    await tgApi("setChatMenuButton", {
      chat_id: chatId,
      menu_button: { type: "web_app", text: t(c.lang, "menu_button"), web_app: { url } },
    });
  }
}

function askPhone(chatId: number, lang: Lang, key = "ask_phone") {
  return sendMessage(chatId, t(lang, key), {
    reply_markup: {
      keyboard: [[{ text: t(lang, "share_phone"), request_contact: true }]],
      resize_keyboard: true,
      one_time_keyboard: true,
    },
  });
}

Deno.serve(async (req) => {
  if (WEBHOOK_SECRET && req.headers.get("x-telegram-bot-api-secret-token") !== WEBHOOK_SECRET) {
    return new Response("forbidden", { status: 403 });
  }
  const update = await req.json().catch(() => ({}));
  const db = adminDb();

  // ---------- Til tanlash tugmasi ----------
  const cq = update.callback_query;
  if (cq?.data?.startsWith("lang:")) {
    const lang = asLang(cq.data.slice(5));
    const chatId = cq.message?.chat?.id ?? cq.from.id;
    await tgApi("answerCallbackQuery", { callback_query_id: cq.id });

    const { data: existing } = await db.from("customers").select("*").eq("tg_id", cq.from.id).maybeSingle();
    if (cq.message) {
      await tgApi("editMessageText", { chat_id: chatId, message_id: cq.message.message_id, text: t(lang, "lang_changed") });
    }

    if (existing?.step === "done") {
      const { data: c } = await db.from("customers")
        .update({ lang, updated_at: new Date().toISOString() }).eq("tg_id", cq.from.id).select().single();
      await showShop(chatId, c as Customer, false);
    } else {
      await db.from("customers").upsert({
        tg_id: cq.from.id, username: cq.from.username ?? null, lang, step: "name", updated_at: new Date().toISOString(),
      });
      await sendMessage(chatId, t(lang, "ask_name"), { reply_markup: { remove_keyboard: true } });
    }
    return json({ ok: true });
  }

  const msg = update.message;
  if (!msg || msg.chat?.type !== "private") {
    // Guruhda faqat /id ishlaydi (admin chat ID ni bilish uchun)
    if (msg?.text?.startsWith("/id")) await sendMessage(msg.chat.id, `Chat ID: <code>${msg.chat.id}</code>`);
    return json({ ok: true });
  }

  const chatId = msg.chat.id;
  const from = msg.from;
  const text = String(msg.text ?? "").trim();

  if (text.startsWith("/id")) {
    await sendMessage(chatId, `Chat ID: <code>${chatId}</code>`);
    return json({ ok: true });
  }

  const { data: cust } = await db.from("customers").select("*").eq("tg_id", from.id).maybeSingle();
  const c = cust as Customer | null;

  // Yangi foydalanuvchi yoki /lang — til tanlash
  if (!c || text.startsWith("/lang") || (text.startsWith("/start") && c.step === "lang")) {
    if (!c) {
      await db.from("customers").insert({ tg_id: from.id, username: from.username ?? null, step: "lang" });
    }
    await sendMessage(chatId, LANG_PROMPT, { reply_markup: LANG_KEYBOARD });
    return json({ ok: true });
  }

  const lang = asLang(c.lang);

  switch (c.step) {
    case "lang":
      await sendMessage(chatId, LANG_PROMPT, { reply_markup: LANG_KEYBOARD });
      break;

    case "name": {
      if (!text || text.startsWith("/") || text.length > 60) {
        await sendMessage(chatId, text.startsWith("/") ? t(lang, "ask_name") : t(lang, "bad_name"));
        break;
      }
      await db.from("customers").update({ name: text, step: "phone", updated_at: new Date().toISOString() }).eq("tg_id", from.id);
      await askPhone(chatId, lang);
      break;
    }

    case "phone": {
      let phone: string | null = null;
      if (msg.contact) {
        if (msg.contact.user_id && msg.contact.user_id !== from.id) {
          await askPhone(chatId, lang, "not_your_contact");
          break;
        }
        phone = normalizePhone(msg.contact.phone_number);
      } else if (text && !text.startsWith("/")) {
        phone = normalizePhone(text);
      }
      if (!phone) {
        await askPhone(chatId, lang, "bad_phone");
        break;
      }
      const { data: done } = await db.from("customers")
        .update({ phone, step: "done", username: from.username ?? null, updated_at: new Date().toISOString() })
        .eq("tg_id", from.id).select().single();
      await showShop(chatId, done as Customer, true);
      break;
    }

    default: // done
      await showShop(chatId, c, false);
  }

  return json({ ok: true });
});
