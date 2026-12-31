# Xozmag Toshkent — Telegram Mini App do'kon

Uy-ro'zg'or va xo'jalik mollari uchun Telegram ichida ochiladigan internet-do'kon.

| Fayl | Nima |
|---|---|
| `index.html` | Mijozlar uchun Mini App: katalog, qidiruv, savat, buyurtma, "Buyurtmalarim" |
| `admin.html` | Admin panel: mahsulotlar (rasm bilan), kategoriyalar, buyurtmalar va statuslar |
| `config.js` | Do'kon nomi, telefon, Supabase manzili va ochiq kaliti |
| `supabase/schema.sql` | Baza jadvallari, xavfsizlik qoidalari, rasm saqlash joyi |
| `supabase/migrations/002_customers_i18n.sql` | Mijozlar jadvali va 3 til (schema.sql'ni oldin ishga tushirganlar uchun) |
| `supabase/migrations/003_banners_images.sql` | Bannerlar va mahsulotga bir nechta rasm (oldin o'rnatganlar uchun) |
| `supabase/migrations/004_settings.sql` | Do'kon sozlamalari: texnik yordam, yetkazib berish narxi, minimal buyurtma, ish vaqti, manzil |
| `supabase/migrations/005_location.sql` | Mijoz joylashuvi (lokatsiya) buyurtmada saqlanadi — 004 dan keyin |
| `supabase/migrations/006_finance.sql` | Moliya: tan narxi (mijozlarga yopiq), sotuvdagi tan narxi, xarajatlar — 005 dan keyin |
| `supabase/migrations/007_variants.sql` | Mahsulot turlari (rang, hid, hajm...): har birining o'z qoldig'i, narxi, rasmi — 006 dan keyin |
| `supabase/migrations/008_broadcasts.sql` | Xabar tarqatish: tarix va botni bloklagan mijozlar — 007 dan keyin |
| `supabase/migrations/009_delete_orders.sql` | Buyurtmalarni o'chirish/tozalash (admin) — faol buyurtmalar qoldig'i omborga qaytadi |
| `supabase/migrations/010_order_item_photo.sql` | Buyurtmadagi har bir tovarning rasmi va kodi (X012) saqlanadi — 007 dan keyin |
| `supabase/migrations/013_delivery_range.sql` | Yetkazib berish narxi oralig'i (dan – gacha) — 004 dan keyin |
| `supabase/functions/` | Server funksiyalari: buyurtma qabul qilish, bot xabarlari |

**Ishlash tartibi:**
1. Mijoz botga `/start` yozadi → **til tanlaydi** (🇺🇿 O'zbekcha / 🇷🇺 Русский / 🇬🇧 English).
2. Bot **ism** so'raydi, keyin **telefon raqam** so'raydi (📱 tugma yoki qo'lda yozish).
3. Ro'yxatdan o'tgach "🛒 Do'konni ochish" tugmasi chiqadi. Mini App mijoz tanlagan tilda ochiladi: tepada qidiruv, ostida kategoriyalar, pastda mahsulotlar.
4. Mijoz buyurtma beradi → sizga Telegram'da xabar keladi → admin panelda statusni o'zgartirasiz → mijozga o'z tilida xabar boradi.

Bot buyruqlari: `/start`, `/lang` (tilni o'zgartirish), `/id` (chat ID).
Ro'yxatdan o'tmagan foydalanuvchi Mini App'ni ochsa, "Avval ro'yxatdan o'ting" oynasi chiqadi.

> `config.js` bo'sh bo'lsa, `index.html` **DEMO rejimida** ochiladi (namuna mahsulotlar bilan). Dizaynni darrov ko'rish uchun qulay.

---

## O'rnatish (taxminan 30–40 daqiqa, hammasi bepul)

### 1. GitHub — saytni joylash
1. GitHub'da yangi repo yarating: **`xozmag-toshkent`** (Public).
2. Shu papkadagi barcha fayllarni repo'ga yuklang (*Add file → Upload files*).
3. *Settings → Pages → Source: Deploy from a branch → `main` / `(root)`* → **Save**.
4. 1–2 daqiqadan keyin sayt ochiladi:
   `https://SIZNING-LOGIN.github.io/xozmag-toshkent/`
   Admin panel: `https://SIZNING-LOGIN.github.io/xozmag-toshkent/admin.html`

### 2. Telegram bot
1. [@BotFather](https://t.me/BotFather) → `/newbot` → nom: `Xozmag Toshkent`, username masalan `xozmag_toshkent_bot`.
2. Bergan **tokenni** saqlab qo'ying (hech kimga bermang).
3. `/mybots` → botingiz → *Bot Settings → Menu Button* → 1-qadamdagi sayt manzilini yuboring, tugma nomi: `Do'kon`.

### 3. Supabase — baza
1. [supabase.com](https://supabase.com) da ro'yxatdan o'ting → **New project** (region: Frankfurt yoki eng yaqini).
2. *SQL Editor → New query* → `supabase/schema.sql` ichidagini to'liq nusxalab qo'ying → **Run**.
   (Agar `schema.sql` ni avvalroq ishga tushirgan bo'lsangiz, endi faqat `supabase/migrations/002_customers_i18n.sql` ni **Run** qiling.)
3. *Project Settings → API* (yoki *API Keys*) dan ikkita qiymatni oling va `config.js` ga yozing:
   - `SUPABASE_URL` — `https://xxxx.supabase.co`
   - `SUPABASE_ANON_KEY` — **anon public** (yoki **publishable**) kalit.
   ⚠️ `service_role` / `secret` kalitni hech qachon `config.js` ga qo'ymang!
4. `config.js` dagi telefon va olib ketish manzilini ham to'ldiring, so'ng GitHub'ga qayta yuklang.

### 4. Admin akkaunt
1. Supabase → *Authentication → Users → Add user → Create new user* → email va parol kiriting, **Auto Confirm** belgilang.
2. `admin.html` ni oching va shu email/parol bilan kiring. "Ruxsat yo'q" chiqadi va pastida bitta SQL qator ko'rsatiladi. Uni nusxalab *SQL Editor* da **Run** qiling.
3. Sahifani yangilang. Endi mahsulot qo'shishingiz mumkin.

### 5. Server funksiyalari (buyurtma qabul qilish uchun shart)
Kompyuteringizda [Node.js](https://nodejs.org) o'rnatilgan bo'lsin. Repo papkasida terminal oching:

```bash
npx supabase login
npx supabase link --project-ref XXXX        # XXXX = Supabase URL dagi qism (https://XXXX.supabase.co)

npx supabase secrets set \
  TELEGRAM_BOT_TOKEN="123456:ABC..." \
  WEBAPP_URL="https://SIZNING-LOGIN.github.io/xozmag-toshkent/" \
  WEBHOOK_SECRET="istalgan-uzun-maxfiy-soz-123" \
  SHOP_NAME="Xozmag Toshkent"

npx supabase functions deploy create-order --no-verify-jwt
npx supabase functions deploy my-orders    --no-verify-jwt
npx supabase functions deploy order-status --no-verify-jwt
npx supabase functions deploy bot-webhook  --no-verify-jwt
npx supabase functions deploy profile      --no-verify-jwt
npx supabase functions deploy broadcast    --no-verify-jwt
```

### 6. Botni serverga ulash (webhook)
Brauzerda quyidagi manzilni oching (o'z qiymatlaringizni qo'ying):
```
https://api.telegram.org/bot<TOKEN>/setWebhook?url=https://XXXX.supabase.co/functions/v1/bot-webhook&secret_token=<WEBHOOK_SECRET>
```
`"ok":true` chiqsa tayyor. Endi botga `/start` yozsangiz, "🛒 Do'konni ochish" tugmasi chiqadi.

### 7. Buyurtma xabarlari qayerga kelsin
1. Botga `/id` yozing. U sizning chat ID'ingizni yuboradi.
   *Bir nechta xodim bo'lsa:* guruh oching, botni qo'shing, guruhda `/id` yozing (ID minus bilan boshlanadi).
2. Uni sozlamaga qo'shing:
   ```bash
   npx supabase secrets set ADMIN_CHAT_ID="123456789"
   ```

✅ Tayyor! Botni ochib, sinov buyurtmasi bering.

---

## Kundalik ish
- **Mahsulot qo'shish:** `admin.html` → Mahsulotlar → *+ Mahsulot qo'shish*. Rasm telefondan ham yuklanadi, avtomatik kichraytiriladi.
- **Mahsulot turlari:** mahsulot oynasida «Tur qo'shish» — masalan Palmolive sovunining 3 xil hidi. Har bir turning o'z qoldig'i, ixtiyoriy narxi, tan narxi, rasmi va rangi bor; mijoz Mini App'da turini tanlaydi.
- **Xabarlar:** barcha mijozlarga bot orqali aksiya/yangilik — 3 tilda, rasm va «Do'konni ochish» tugmasi bilan. Avval «Sinov — guruhga», keyin «Yuborish». Haftasiga 1–2 tadan oshirmang.
- **Moliya:** sotuv, tan narxi, yalpi va sof foyda, marja, xarajatlar, mahsulot va kategoriyalar bo'yicha foyda, Excel (CSV) eksport. Mahsulotga «Tan narxi» kiritilsa foyda hisoblanadi.
- **Sozlamalar:** texnik yordam Telegram username'i, yetkazib berish narxi (bitta narx buyurtmaga avtomatik qo'shiladi; «gacha» narxi, masalan «40 000 so'mgacha», faqat ko'rsatiladi, aniq narxni operator aytadi va buyurtmadagi «Dostavka narxi» katagiga yozadi — jami summa va Moliyaga qo'shiladi), minimal buyurtma, ish vaqti, to'lov, do'kon manzili (kiritilsa «Olib ketish» ochiladi).
- **Bosh panel:** tushum, buyurtmalar soni, o'rtacha chek, kunlik tushum grafigi, eng ko'p sotilganlar, kam qolgan mahsulotlar (7 / 30 / 90 kun).
- **Tezkor tahrir:** Mahsulotlar ro'yxatida narx yoki qoldiqni bosib o'zgartiring va Enter bosing — darhol saqlanadi.
- **Bannerlar:** Mini App tepasidagi aylanadigan reklama. Rang, rasm, 3 tildagi matn va bosilganda ochiladigan kategoriya tanlanadi.
- **Qorong'i rejim:** admin panelning chap pastida (telefonda — "Yana" menyusida).
- **3 til:** mahsulot va kategoriyaning ruscha/inglizcha nomini kiritsangiz, mijoz o'z tilida ko'radi. Bo'sh qolsa, o'zbekchasi chiqadi.
- **Mijozlar:** *👥 Mijozlar* bo'limida ro'yxatdan o'tganlarning ismi, telefoni va tili ko'rinadi.
- **Chegirma:** "Eski narx" ga avvalgi narxni yozing. Katalogda `−17%` belgisi chiqadi.
- **Qoldiq:** son yozsangiz, har buyurtmada avtomatik kamayadi, 0 bo'lsa "Tugagan" deb ko'rsatiladi. Bo'sh qoldirsangiz, cheklanmagan bo'ladi.
- **Bekor qilish:** buyurtma "Bekor qilindi" bo'lsa, mahsulotlar omborga qaytadi.
- **Vaqtincha yashirish:** mahsulotdan "Sotuvda" belgisini olib tashlang.

## Xavfsizlik
- Narx va jami summa **serverda, bazadagi narxdan** hisoblanadi. Mijoz brauzerda narxni o'zgartira olmaydi.
- Har bir buyurtma Telegram imzosi (`initData`) bilan tekshiriladi. Buyurtmani faqat bot orqali ochilgan ilovadan berish mumkin.
- Buyurtmalar va mijoz ma'lumotlarini faqat `admins` jadvalidagi foydalanuvchilar ko'radi.
