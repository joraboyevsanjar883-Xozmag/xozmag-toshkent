// Umumiy yordamchilar: CORS, Telegram initData tekshiruvi, bot API, tarjimalar
import { createClient } from "jsr:@supabase/supabase-js@2";

export const BOT_TOKEN = Deno.env.get("TELEGRAM_BOT_TOKEN") ?? "";
export const ADMIN_CHAT_ID = Deno.env.get("ADMIN_CHAT_ID") ?? "";
export const SHOP_NAME = Deno.env.get("SHOP_NAME") ?? "Xozmag Toshkent";
export const WEBAPP_URL = Deno.env.get("WEBAPP_URL") ?? "";

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-user-token",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

export function adminDb() {
  return createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );
}

// ---------- Telegram initData tekshiruvi ----------
const enc = new TextEncoder();

async function hmac(key: BufferSource, data: string) {
  const k = await crypto.subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return await crypto.subtle.sign("HMAC", k, enc.encode(data));
}

function toHex(buf: ArrayBuffer) {
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export interface TgUser {
  id: number;
  first_name?: string;
  last_name?: string;
  username?: string;
  language_code?: string;
}

/**
 * Telegram WebApp initData ni bot tokeni bilan tekshiradi.
 * https://core.telegram.org/bots/webapps#validating-data-received-via-the-mini-app
 */
export async function verifyInitData(initData: string, maxAgeSec = 86400): Promise<TgUser | null> {
  if (!initData || !BOT_TOKEN) return null;
  const params = new URLSearchParams(initData);
  const hash = params.get("hash");
  if (!hash) return null;
  params.delete("hash");

  const dataCheckString = [...params.entries()]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([k, v]) => `${k}=${v}`)
    .join("\n");

  const secret = await hmac(enc.encode("WebAppData"), BOT_TOKEN);
  const calc = toHex(await hmac(secret, dataCheckString));
  if (calc !== hash) return null;

  const authDate = Number(params.get("auth_date") ?? 0);
  if (!authDate || Date.now() / 1000 - authDate > maxAgeSec) return null;

  try {
    return JSON.parse(params.get("user") ?? "null");
  } catch {
    return null;
  }
}

// ---------- Bot API ----------
export async function tgApi(method: string, body: Record<string, unknown>) {
  if (!BOT_TOKEN) return null;
  try {
    const r = await fetch(`https://api.telegram.org/bot${BOT_TOKEN}/${method}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
    const d = await r.json();
    if (!d.ok) console.error(method, d);
    return d;
  } catch (e) {
    console.error(method, e);
    return null;
  }
}

export function sendMessage(chatId: string | number, text: string, extra: Record<string, unknown> = {}) {
  if (!chatId) return Promise.resolve(null);
  return tgApi("sendMessage", { chat_id: chatId, text, parse_mode: "HTML", disable_web_page_preview: true, ...extra });
}

export function esc(s: unknown) {
  return String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

export function som(n: number | string, lang: Lang = "uz") {
  const num = Math.round(Number(n)).toString().replace(/\B(?=(\d{3})+(?!\d))/g, " ");
  return `${num} ${T[lang].currency}`;
}

// ---------- Tarjimalar (bot va mijozga xabarlar) ----------
export type Lang = "uz" | "ru" | "en";
export const LANGS: Lang[] = ["uz", "ru", "en"];
export const asLang = (l: unknown): Lang => (LANGS.includes(l as Lang) ? (l as Lang) : "uz");

export const T: Record<Lang, Record<string, string>> = {
  uz: {
    currency: "so'm",
    ask_name: "Ismingizni yozing:",
    ask_phone: "Telefon raqamingizni yuboring. Pastdagi tugmani bosing yoki raqamni +998 XX XXX XX XX ko'rinishida yozing.",
    share_phone: "📱 Raqamni yuborish",
    bad_name: "Iltimos, ismingizni matn ko'rinishida yozing.",
    bad_phone: "Raqam noto'g'ri. Pastdagi tugmani bosing yoki +998 XX XXX XX XX ko'rinishida yozing.",
    not_your_contact: "Iltimos, o'zingizning raqamingizni yuboring (pastdagi tugma orqali).",
    registered: "✅ Ro'yxatdan o'tdingiz, {name}!\n\nEndi do'konni ochib, xarid qilishingiz mumkin 👇",
    welcome_back: "Xush kelibsiz, {name}! 👋\n\n<b>{shop}</b> — do'konni ochish uchun tugmani bosing 👇",
    open_shop: "🛒 Do'konni ochish",
    menu_button: "Do'kon",
    lang_changed: "Til o'zgartirildi: O'zbekcha 🇺🇿",
    order_ok: "✅ <b>{shop}</b>: buyurtmangiz #{id} qabul qilindi.\n{total_label}: <b>{total}</b>{delivery_note}\n\nTez orada siz bilan bog'lanamiz.",
    total: "Jami", total_nod: "Jami (dostavkasiz)", delivery_excl: "\n🚚 Dostavka narxi masofaga qarab, uni operator aytadi.",
    order_status: "<b>{shop}</b>\nBuyurtma #{id}: {status}",
    st_new: "🆕 Yangi", st_confirmed: "✅ Tasdiqlandi", st_delivering: "🚚 Yo'lda", st_done: "📦 Yetkazildi", st_cancelled: "❌ Bekor qilindi",
  },
  ru: {
    currency: "сум",
    ask_name: "Напишите ваше имя:",
    ask_phone: "Отправьте ваш номер телефона. Нажмите кнопку ниже или напишите номер в формате +998 XX XXX XX XX.",
    share_phone: "📱 Отправить номер",
    bad_name: "Пожалуйста, напишите имя текстом.",
    bad_phone: "Неверный номер. Нажмите кнопку ниже или напишите в формате +998 XX XXX XX XX.",
    not_your_contact: "Пожалуйста, отправьте свой номер (кнопкой ниже).",
    registered: "✅ Вы зарегистрированы, {name}!\n\nТеперь можно открыть магазин и делать покупки 👇",
    welcome_back: "С возвращением, {name}! 👋\n\n<b>{shop}</b> — нажмите кнопку, чтобы открыть магазин 👇",
    open_shop: "🛒 Открыть магазин",
    menu_button: "Магазин",
    lang_changed: "Язык изменён: Русский 🇷🇺",
    order_ok: "✅ <b>{shop}</b>: ваш заказ #{id} принят.\n{total_label}: <b>{total}</b>{delivery_note}\n\nМы скоро с вами свяжемся.",
    total: "Итого", total_nod: "Итого (без доставки)", delivery_excl: "\n🚚 Стоимость доставки зависит от расстояния, её назовёт оператор.",
    order_status: "<b>{shop}</b>\nЗаказ #{id}: {status}",
    st_new: "🆕 Новый", st_confirmed: "✅ Подтверждён", st_delivering: "🚚 В пути", st_done: "📦 Доставлен", st_cancelled: "❌ Отменён",
  },
  en: {
    currency: "UZS",
    ask_name: "Please enter your name:",
    ask_phone: "Send your phone number. Tap the button below or type it as +998 XX XXX XX XX.",
    share_phone: "📱 Share phone number",
    bad_name: "Please type your name as text.",
    bad_phone: "Invalid number. Tap the button below or type it as +998 XX XXX XX XX.",
    not_your_contact: "Please share your own number (using the button below).",
    registered: "✅ You're registered, {name}!\n\nNow you can open the shop and place orders 👇",
    welcome_back: "Welcome back, {name}! 👋\n\n<b>{shop}</b> — tap the button to open the shop 👇",
    open_shop: "🛒 Open shop",
    menu_button: "Shop",
    lang_changed: "Language changed: English 🇬🇧",
    order_ok: "✅ <b>{shop}</b>: your order #{id} has been received.\n{total_label}: <b>{total}</b>{delivery_note}\n\nWe'll contact you shortly.",
    total: "Total", total_nod: "Total (without delivery)", delivery_excl: "\n🚚 Delivery price depends on the distance, the operator will tell you the price.",
    order_status: "<b>{shop}</b>\nOrder #{id}: {status}",
    st_new: "🆕 New", st_confirmed: "✅ Confirmed", st_delivering: "🚚 On the way", st_done: "📦 Delivered", st_cancelled: "❌ Cancelled",
  },
};

export function t(lang: Lang, key: string, vars: Record<string, string | number> = {}) {
  let s = T[lang][key] ?? T.uz[key] ?? key;
  for (const [k, v] of Object.entries(vars)) s = s.replaceAll(`{${k}}`, String(v));
  return s;
}

export function webAppUrl(lang: Lang) {
  if (!WEBAPP_URL) return "";
  return WEBAPP_URL + (WEBAPP_URL.includes("?") ? "&" : "?") + "lang=" + lang;
}

// Admin uchun status nomlari (o'zbekcha)
export const STATUS_LABEL: Record<string, string> = {
  new: T.uz.st_new,
  confirmed: T.uz.st_confirmed,
  delivering: T.uz.st_delivering,
  done: T.uz.st_done,
  cancelled: T.uz.st_cancelled,
};

// Admin panel so'rovi: Supabase Auth tokeni ("x-user-token") va admins jadvalini tekshiradi
export async function requireAdmin(req: Request): Promise<{ id: string } | null> {
  const token = req.headers.get("x-user-token") ?? "";
  if (!token) return null;
  const db = adminDb();
  const { data: u } = await db.auth.getUser(token);
  if (!u?.user) return null;
  const { data: a } = await db.from("admins").select("user_id").eq("user_id", u.user.id).maybeSingle();
  return a ? { id: u.user.id } : null;
}
