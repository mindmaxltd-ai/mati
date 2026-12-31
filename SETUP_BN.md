# মাটি চালু করার ধাপ

সময় নিয়ে একটা একটা করে করুন। কোনো চাবি (key) চ্যাটে বা GitHub-এর ফাইলে লিখবেন না, শুধু নিচে বলা Secrets-এর ঘরে দেবেন।

## ১. Supabase
1. supabase.com → **New project** → নাম `mati`, Region: Singapore বা Mumbai। Database password লিখে রাখুন।
2. **Project Settings → API** থেকে দুটো জিনিস কপি করুন: Project URL আর `anon` key।
3. **Authentication → Sign In / Providers** → "Allow new users to sign up" **বন্ধ** করুন। (অ্যাপ নিজে SMS কোড দিয়ে অ্যাকাউন্ট খোলে।)
4. Email provider চালু থাকবে।

## ২. GitHub
1. নতুন **Private** repo খুলুন, নাম `mati`।
2. zip খুলে ভেতরের সব ফাইল আপলোড করুন। `.github` ফোল্ডারটাও যেন যায় (ফোনে লুকানো থাকতে পারে, কম্পিউটার থেকে করা ভালো)।
3. `web/config.js` খুলে `SUPABASE_URL` আর `SUPABASE_ANON_KEY` বসান। এ দুটো প্রকাশ্য হলেও সমস্যা নেই।
4. **Settings → Secrets and variables → Actions → Secrets**:

| নাম | কী বসাবেন |
| --- | --- |
| `SUPABASE_ACCESS_TOKEN` | supabase.com → Account → Access Tokens |
| `SUPABASE_DB_PASSWORD` | ধাপ ১-এর database password |
| `SMS_API_KEY` | sms.net.bd-এর চাবি |
| `RECEIPT_SECRET` | নিজে বানানো ১৬+ অক্ষরের গোপন লেখা (Collector-এও একই) |
| `RESEND_API_KEY` | resend.com-এর চাবি (ইমেইল কোডের জন্য) |
| `RESEND_FROM` | যেমন `MATI <no-reply@mindmaxgroup.com>` (Resend-এ ডোমেইন যাচাই করা থাকতে হবে) |
| `EMBED_API_KEY` | ঐচ্ছিক: OpenAI-এর চাবি, অর্থ বুঝে খোঁজার (ভেক্টর সার্চ) জন্য। না দিলে শব্দ মিলিয়ে খুঁজবে |
| `OPENAI_API_KEY` | মাটি AI-এর জন্য: platform.openai.com-এর চাবি। এটা ChatGPT-র মাসিক সাবস্ক্রিপশন থেকে আলাদা, ব্যবহার অনুযায়ী খরচ। একই চাবিতে অর্থ বুঝে খোঁজাও চলে। না দিলে শুধু তৈরি উত্তর চলবে |
| `ANTHROPIC_API_KEY` | চালান স্ক্যানের জন্য: platform.claude.com-এর চাবি। প্রতি স্ক্যানে অল্প খরচ হয়। না দিলে স্ক্যান বন্ধ থাকবে, মুখে বলা আর হাতে লেখা চলবে |
| `SSLCZ_STORE_ID`, `SSLCZ_STORE_PASSWORD`, `SSLCZ_LIVE` | ঐচ্ছিক: SSLCommerz। আসল টাকার জন্য `SSLCZ_LIVE` = `true` |
| `MINDMAX_SITE_KEY` | MindMax Pay Supabase-এ `select private.hub_new_site_key('mati');` চালিয়ে পাওয়া চাবি |

5. একই পাতার **Variables**:

| নাম | কী বসাবেন |
| --- | --- |
| `SUPABASE_PROJECT_REF` | Project URL-এর মাঝের অংশ (`https://`**এই অংশ**`.supabase.co`) |
| `APP_URL` | অ্যাপের আসল ঠিকানা, শেষে `/` ছাড়া। যেমন `https://mati.poisa.org` |

6. **Actions → Deploy server → Run workflow**। সবুজ টিক এলে ডাটাবেস আর ফাংশন তৈরি।

## ৩. ওয়েবসাইট
**Netlify বা Cloudflare Pages:** repo যুক্ত করুন, build command খালি, publish folder `web`। তারপর নিজের ডোমেইন যোগ করুন।
**GitHub Pages:** Settings → Pages → Source: GitHub Actions, তারপর Actions → Deploy web। (Private repo-তে GitHub-এর পেইড প্ল্যান লাগে।)

## ৪. সুপার অ্যাডমিন
অ্যাপ খুলে **01745069310** নম্বর বা **mindmaxltd@gmail.com** ইমেইল দিয়ে অ্যাকাউন্ট খুলুন। কোড মিললেই "সুপার অ্যাডমিন" ড্যাশবোর্ড আসবে।
আরেকটি নম্বর যোগ করতে, তিনি অ্যাকাউন্ট খোলার **আগে** Supabase SQL Editor-এ চালান:
```sql
update private.config set value = '01745069310,01XXXXXXXXX' where key = 'superadmin_phones';
```

## ৫. প্রথম ইউনিয়ন
প্রথমবার কোনো ইউনিয়ন চালু নেই, তাই একবার SQL Editor-এ (নাম বদলে):
```sql
update unions set active = true where district_en = 'Narail' and upazila_en = 'Lohagara' and name_en = 'ইউনিয়নের ইংরেজি নাম';
```
ঠিক নাম দেখতে: `select id, name_bn, name_en from unions where upazila_en = 'Lohagara' and district_en = 'Narail';`
1. সলোপ্রেনার নিজে অ্যাকাউন্ট খুলে ইউনিয়ন বাছবেন, NID দেবেন।
2. আপনি: সুপার অ্যাডমিন → মানুষ → নম্বর খুঁজে "NID মিলেছে"।
3. সুপার অ্যাডমিন → ইউনিয়ন → "সলোপ্রেনার বা বোর্ড সদস্য বসান"। একইভাবে ৯ জন বোর্ড সদস্য।

এরপর নতুন ইউনিয়নে সলোপ্রেনার বসালেই ইউনিয়নটা নিজে চালু হবে।

## ৬. পেমেন্ট
1. সুপার অ্যাডমিন → সেটিংস → টাকা আসার নম্বর (মাটির আলাদা ট্রাস্ট হিসাবের) বসান। বাংলা QR-এর জন্য ব্যাংকের দেওয়া QR-এর ভেতরের লেখাটা দিন।
2. MindMax Pay-এর সাইট তালিকায় মাটির ডোমেইন অনুমোদিত আছে কি না দেখুন (না থাকলে `return_url_not_allowed` আসবে)।
3. MindMax Collector অ্যাপে মাটির সারি: ঠিকানা `https://<PROJECT_REF>.supabase.co/functions/v1/receipt`, পাসওয়ার্ড `RECEIPT_SECRET`।
4. **৳২০ দিয়ে পরীক্ষা করুন**: EPS একবার, বিকাশ TrxID একবার, নগদ একবার।

"আসল টাকা নেওয়া" শুরুতে বন্ধ থাকে। অনুমোদন আর ট্রাস্ট হিসাব হাতে এলে সেটিংস থেকে খুলবেন।

## ৭. চালুর পর দেখে নিন
- Supabase → **Storage**: `files`, `kyc` আর `shop` নামে তিনটা ঘর আছে কি না, সবই **Private** কি না।
- Supabase → **Realtime → Settings**: "Allow public access" বন্ধ রাখুন।
- দুই ফোনে চ্যাট, কল আর ফাইল পাঠিয়ে দেখুন। মোবাইল ডেটায় কল না লাগলে TURN সার্ভার লাগবে, আমাকে জানাবেন।
- SSLCommerz বসালে SQL Editor-এ একবার: `update settings set value = '{"eps":true,"ssl":true}' where key = 'gateways';`

- একটা আসল চালান স্ক্যান করে প্রতিটা সংখ্যা মিলিয়ে দেখুন। হাতের লেখা চালানে ভুল পড়তে পারে, তাই দোকানদার আর সলোপ্রেনার দুজনেই মিলিয়ে নেবেন।
- মুখে বলা ফোনের ব্রাউজারের নিজস্ব সুবিধা (Chrome-এ শব্দ Google-এর কাছে যায়)। Android APK-তে মাইক বোতাম না চললে কিবোর্ডের মাইক দিয়ে বলা যাবে।

- **পুশ নোটিফিকেশন:** Supabase → Database → Extensions-এ `pg_cron` আর `pg_net` চালু করুন। তারপর অ্যাপে সুপার অ্যাডমিন → "পুশ চালু করুন" একবার চাপুন। কোনো চাবি লাগে না, খরচও নেই। এরপর প্রত্যেকে নিজের ফোনে "নোটিফিকেশন" থেকে চালু করবেন। iPhone-এ আগে Home Screen-এ যোগ করতে হয়। Capacitor APK-তে এই পুশ আসে না; Chrome থেকে "অ্যাপ হিসেবে ব্যবহার করুন" চেপে বসালে আসে।
- **ব্লকচেইন সিল:** ওপরের একই "পুশ ও সিল চালু" চাপলেই চালু হয়। প্রতিদিন সব খাতার একটা ছাপ OpenTimestamps দিয়ে Bitcoin-এ সিল হয়। খরচ নেই, কোনো কয়েন কেনা বা রাখা হয় না। প্রথম সিল "ব্লকচেইনে সিল" হতে কয়েক ঘণ্টা লাগে। সিলের আগের ভুল তথ্য এতে ধরা পড়ে না; সিল শুধু প্রমাণ করে যে পরে কেউ খাতা বদলায়নি।
- **প্রোফাইলের ছবি:** Storage-এ `faces` নামে আরেকটা Private ঘর থাকবে।
- **ম্যাপ:** OpenStreetMap-এর বিনা পয়সার ম্যাপ, কম-মাঝারি ব্যবহারের জন্য। হাজার হাজার মানুষ ব্যবহার শুরু করলে নিজের ম্যাপ সেবা নিয়ে `config.js`-এ `TILES` আর `netlify.toml`-এর `img-src` বদলাতে হবে।
- **দোকান যাচাই:** সলোপ্রেনারকে দোকানে দাঁড়িয়ে অনুমোদন দিতে হয়। ভুয়া GPS অ্যাপ দিয়ে ঠকানো সম্ভব, তাই ছবি আর বোর্ডের চোখও লাগবে।
- **কেন্দ্রীয় বোর্ড:** ইউনিয়ন → "সলোপ্রেনার বা বোর্ড সদস্য বসান" → "কেন্দ্রীয় বোর্ড, ঢাকা"। ৩ জন একমত হলে ইউনিয়নে নতুন টাকা থামে।
- **ওয়ালেট দিয়ে কেনাকাটা** শুরুতে বন্ধ। এটা পেমেন্ট সেবার আওতায় পড়তে পারে, তাই অনুমোদন জেনে সেটিংস থেকে খুলবেন।
- **জামিনদার:** অ্যাপের সম্মতি লিখিত রেকর্ড, স্ট্যাম্প কাগজের চুক্তির বদল নয়। চুক্তির খসড়া আইনজীবীকে দিয়ে করান।
- **মাটি AI:** সাইন ইন ছাড়া আর সাইন ইন করে একটা করে প্রশ্ন করুন। OpenAI-এর পাতায় মাসিক খরচের সীমা (budget) বসিয়ে দিন। দিনে সীমা: একজন ৪০টি, অতিথি ৮টি, সবাই মিলে ৩,০০০টি। বদলাতে SQL Editor-এ: `update settings set value = '5000' where key = 'ai_total_day';` মডেল বদলাতে: `supabase secrets set CHAT_MODEL=...`
- **অ্যাপ হিসেবে ব্যবহার করুন:** আসল ঠিকানা (https) Chrome-এ খুলে বাম দিকের বোতাম চাপুন। iPhone আর Firefox নিজে থেকে বসাতে দেয় না, তাই সেখানে ধাপগুলো দেখাবে।

## ৮. Android
Actions → **Android app** → Run workflow → শেষে `mati-apk` নামিয়ে ফোনে বসান। এটা পরীক্ষার APK; Google Play-র জন্য আলাদা সই করা ফাইল লাগবে।

## সমস্যা হলে
| যা দেখবেন | কী করবেন |
| --- | --- |
| SMS আসে না | `SMS_API_KEY` ঠিক আছে কি না, sms.net.bd-তে ব্যালেন্স আছে কি না দেখুন |
| `MINDMAX_SITE_KEY missing` | Secret বসিয়ে আবার Deploy server চালান |
| ইন্টারনেট নেই বলছে, অথচ আছে | `APP_URL` অ্যাপের ঠিকানার সাথে হুবহু মেলে কি না দেখুন |
| TrxID নিজে মেলে না | সুপার অ্যাডমিন → টাকা → "এসেছে"। SMS-এর লেখা আমাকে দিন, মিলিয়ে দেব |
