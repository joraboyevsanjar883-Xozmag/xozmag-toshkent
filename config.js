// =============================================================
// Xozmag Toshkent — sozlamalar
// Supabase > Project Settings > API (yoki "API Keys") bo'limidan oling.
// Bu kalitlar ochiq (public) — ularni saytga qo'yish xavfsiz.
// service_role / secret kalitni HECH QACHON bu yerga qo'ymang!
// Ikkalasi bo'sh qolsa, ilova DEMO rejimida ishlaydi (namuna mahsulotlar bilan).
//
// Do'kon ma'lumotlari: bo'sh ("") qoldirilgan qator mijozga ko'rsatilmaydi.
// Matnni 3 tilda yozish mumkin: { uz: "...", ru: "...", en: "..." }
// =============================================================
window.APP_CONFIG = {
  SHOP_NAME: "Xozmag Toshkent",
  SHOP_TAGLINE: "Uy-ro'zg'or va xo'jalik mollari",
  SUPABASE_URL: "https://jygxrficycwfggjrmllf.supabase.co",
  SUPABASE_ANON_KEY: "sb_publishable_Shbpz2qJxq8jkeQAL9dfIA_jeXNRuT1",

  // --- Bog'lanish ---
  SHOP_PHONE: "",          // masalan: "+998 90 123 45 67"
  SUPPORT_TG: "",          // savollar uchun Telegram username, masalan: "xozmag_admin"

  // --- Manzil (olib ketish uchun ham shu ko'rsatiladi) ---
  PICKUP_ADDRESS: "",      // masalan: { uz: "Toshkent, Chilonzor tumani, ...", ru: "Ташкент, Чиланзарский район, ...", en: "..." }
  MAP_URL: "",             // ixtiyoriy: Yandex yoki Google xarita havolasi (bo'sh bo'lsa manzil bo'yicha qidiriladi)

  // --- Shartlar ---
  WORK_HOURS: "",          // masalan: { uz: "Har kuni 09:00–20:00", ru: "Ежедневно 09:00–20:00", en: "Daily 9:00–20:00" }
  DELIVERY_INFO: "",       // masalan: { uz: "Toshkent bo'ylab, narxi operator bilan kelishiladi", ru: "...", en: "..." }
  PAYMENT_INFO: "",        // masalan: { uz: "Naqd yoki karta orqali, qabul qilishda", ru: "...", en: "..." }
  MIN_ORDER: 0,            // minimal buyurtma summasi, so'mda (0 = cheklovsiz)
};
