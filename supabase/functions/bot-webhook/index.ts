// Bot /start ga javob beradi va "Do'konni ochish" tugmasini ko'rsatadi.
// Shuningdek /id buyrug'i — chat ID ni bilish uchun (ADMIN_CHAT_ID sozlashda kerak).
import { esc, json, sendMessage, SHOP_NAME } from "../_shared/common.ts";

const WEBAPP_URL = Deno.env.get("WEBAPP_URL") ?? "";
const WEBHOOK_SECRET = Deno.env.get("WEBHOOK_SECRET") ?? "";

Deno.serve(async (req) => {
  if (WEBHOOK_SECRET && req.headers.get("x-telegram-bot-api-secret-token") !== WEBHOOK_SECRET) {
    return new Response("forbidden", { status: 403 });
  }
  const update = await req.json().catch(() => ({}));
  const msg = update.message;
  if (!msg?.text) return json({ ok: true });

  const chatId = msg.chat.id;
  const text = String(msg.text).trim();

  if (text.startsWith("/id")) {
    await sendMessage(chatId, `Chat ID: <code>${chatId}</code>`);
  } else {
    await sendMessage(
      chatId,
      `Assalomu alaykum, ${esc(msg.from?.first_name ?? "")}! 👋\n\n` +
        `<b>${esc(SHOP_NAME)}</b> — uy-ro'zg'or va xo'jalik mollari.\n` +
        `Quyidagi tugma orqali katalogni ochib, buyurtma bering.`,
      WEBAPP_URL
        ? { reply_markup: { inline_keyboard: [[{ text: "🛒 Do'konni ochish", web_app: { url: WEBAPP_URL } }]] } }
        : {},
    );
  }
  return json({ ok: true });
});
