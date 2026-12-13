# Paradox Cloud MCP Relay (Google Cloud Run ↔ Gemini Task Mode)

خادم **MCP Streamable HTTP + OAuth 2.1 + PKCE + WebSocket** خفيف ومجاني بدون أي مكتبات خارجية (`Node.js 22`)، يربط تطبيق **Paradox** على تابلت Android مباشرة بوضع **Gemini Task Mode** عبر **Google Cloud Run**، مع دعم كامل لتبادل **الصور والصوت** عبر روابط HTTPS موقّعة أو محتوى MCP Multimodal دون تضخيم ملفات JSON.

---

## لماذا هذا الحل مجاني؟
1. **Cloud Run Always Free:** يمنحك مليوني طلب شهرياً و360,000 GB-ثانية مجاناً، ومع ضبط `--min-instances 0 --max-instances 1` ينام الخادم عند عدم الاستخدام.
2. **رصيد Google AI Pro ($10/شهرياً):** يغطي أي استهلاك إضافي أو تخزين في **Cloud Storage** إذا رغبت بتفعيله.
3. **بدون قاعدة بيانات أو Redis:** رموز OAuth 2.1 والروابط الموقّعة للميديا مشفّرة بـ HMAC (`SIGNING_SECRET`) بحيث تبقى الجلسات صالحة حتى بعد توقف الحاوية وإعادة تشغيلها.

---

## خطوة 1: تجهيز حساب Google Cloud (لمرة واحدة)
1. فعّل رصيد الـ `$10/شهرياً` الخاص باشتراك **Google AI Pro** من صفحة **Google Developer Program → My Benefits → GenAI & Google Cloud monthly credits** واربطه بحساب الفوترة مع خيار *Always use this billing account*.
2. يُنصح بإنشاء **Budget Alert** على `$1` صافي في Google Cloud Billing.
3. تأكد من تثبيت `gcloud` وتسجيل الدخول:
   ```bash
   gcloud auth login
   gcloud config set project YOUR_GCP_PROJECT_ID
   gcloud services enable run.googleapis.com cloudbuild.googleapis.com
   ```

---

## خطوة 2: نشر السيرفر على Cloud Run بأمر واحد
من داخل مجلد `cloud_mcp_relay`:
```bash
chmod +x deploy_cloud_run.sh
./deploy_cloud_run.sh
```

> **خيار اختياري للوسائط الكبيرة (Cloud Storage):**
> الافتراضي يستخدم ذاكرة `/tmp` السريعة داخل Cloud Run (حتى 25 MB لكل ملف). إذا أردت حفظ الصور والأصوات في Bucket خاص على Google Cloud Storage:
> ```bash
> GCS_BUCKET=my-paradox-media-bucket ./deploy_cloud_run.sh
> ```

بعد انتهاء النشر سيطبع السكربت رابطين:
- **رابط التطبيق في التابلت:** `https://paradox-mcp-relay-xxxx.a.run.app`
- **رابط Gemini MCP:** `https://paradox-mcp-relay-xxxx.a.run.app/mcp`

---

## خطوة 3: ربط التابلت و Gemini Task Mode
1. افتح تطبيق **Paradox** على التابلت → لوحة **مخصص** → تبويب **الذكاء AI**.
2. في بطاقة **الربط السحابي — Gemini Task Mode**:
   - الصق رابط الخدمة (`https://paradox-mcp-relay-xxxx.a.run.app`).
   - اضغط **اتصال**. سيظهر لك **رمز الاقتران (6 أرقام)**.
3. من المتصفح على `gemini.google.com` (تأكد من تفعيل **Activity / History** في إعدادات Gemini):
   - افتح **Settings → Connected Apps** (أو **Customize → Connectors**).
   - اختر **Add a custom app** (أو **+ Custom**).
   - الصق رابط MCP: `https://paradox-mcp-relay-xxxx.a.run.app/mcp` واترك الحقول المتقدمة فارغة (يدعم Dynamic Client Registration تلقائياً).
   - اضغط **Next / Connect** → في نافذة الموافقة أدخل **رمز الاقتران** الظاهر على التابلت.
4. في وضع **Task** (أو المحادثة) اكتب `@` واختر **Paradox**!

---

## أمثلة أوامر لـ Gemini Task Mode مع الصور والصوت
- `استخدم @Paradox لقراءة المشروع الحالي وصوّر لي إطار عند الثانية 2.5 عبر render_preview_frame ثم حسّن حركة الكاميرا.`
- `استخدم @Paradox لتحليل إيقاع الصوت عبر analyze_audio_beats ثم أنشئ كيفريمات نبض للمجسم متزامنة مع كل ضربة إيقاع.`
- `استخدم @Paradox لاستيراد هذه الصورة/الملف الصوتي عبر import_asset_from_url وأضفه كطبقة أمامية في المشهد.`

---

## تشغيل الاختبارات محلياً
```bash
npm test
```
