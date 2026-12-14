# Hook — منصة سوق متعدد التجار لغزة

**مشروع تخرج — المجموعة G02**
قائد المجموعة: أحمد · الأعضاء: لؤي عكاشة، ملك أبو سلطان

---

## نبذة عن المشروع

Hook (هوك) منصة ويب عربية لسوق إلكتروني متعدد التجار في قطاع غزة. يجمع التطبيق أربعة أدوار في حساب واحد:

- **الزبون:** يتصفح المتاجر والعروض، يضيف للسلة، يطلب، يدفع مسبقاً عبر محفظة جوال باي، ويتابع طلبه ويراسل التاجر والسائق.
- **التاجر:** ينشئ متجره، يضيف المنتجات والعروض (نسبة خصم أو سعر جديد لمدة محددة)، ويدير الطلبات خطوة بخطوة.
- **السائق (المندوب):** يرى الطلبات المدفوعة في منطقته، يقدّم عرض سعر ووقت توصيل، ويتابع أرباحه كرصيد عند Hook.
- **المدير:** يعتمد الدفعات والمتاجر والسائقين، ويرى ملخص العمولات والأرصدة، ويرد على محادثات الدعم الفني.

أهم ما يميز المشروع:

- الدفع مسبق بالكامل عبر جوال باي، بدون دفع عند الاستلام.
- سعر التوصيل بمزايدة السائقين، مع خيار التوصيل المجمّع الأرخص.
- كل الحسابات (الأسعار، العمولة، العروض) تتم على الخادم، والمتصفح لا يُوثق به.
- أمان على مستوى الصفوف (RLS) في كل جداول قاعدة البيانات.
- محادثة داخل التطبيق بين الزبون والتاجر والسائق، ومحادثة دعم فني.
- إشعارات فورية (Web Push).

## مكونات المستودع

| المجلد / الملف | المحتوى |
|---|---|
| `frontend/index.html` | التطبيق الفعلي: ملف HTML واحد (HTML + CSS + JavaScript) متصل بقاعدة بيانات Supabase |
| `preview-demo.html` | نسخة معاينة تعمل بدون إنترنت ببيانات تجريبية، للدخول مباشرة كزبون أو تاجر أو سائق أو مدير |
| `supabase/migrations/` | 61 ملف SQL تبني قاعدة البيانات بالترتيب: 33 جدولاً، الصلاحيات (RLS)، الدوال (place_order وغيرها)، والاختبارات |
| `supabase/functions/push/` | دالة Edge لإرسال الإشعارات الفورية |
| `Team-Work.docx` | ملف مساهمات أعضاء الفريق |

## التقنيات المستخدمة

- الواجهة: HTML و CSS و JavaScript (بدون إطار عمل)، تصميم عربي من اليمين لليسار.
- الخادم وقاعدة البيانات: Supabase (PostgreSQL، المصادقة، التخزين، Realtime، Edge Functions).
- الاستضافة: Netlify.

## طريقة التشغيل

1. **نسخة المعاينة:** افتح `preview-demo.html` في أي متصفح، واختر الدور من أسفل شاشة الدخول. لا تحتاج حساباً ولا تحفظ شيئاً.
2. **التطبيق الفعلي:** افتح `frontend/index.html` من خادم ويب (أو الرابط المباشر أدناه)، ثم أنشئ حساباً بالبريد وكلمة المرور.
3. **قاعدة البيانات من الصفر:** أنشئ مشروع Supabase جديداً، ونفّذ ملفات `supabase/migrations` بالترتيب حسب أسمائها، ثم ضع رابط المشروع ومفتاحه العام (publishable) في أعلى كود `frontend/index.html`.

الرابط المباشر: https://hook-souq.netlify.app

## ملاحظة أمان

لا يحتوي المستودع على أي كلمة مرور أو مفتاح سري. المفتاح الموجود في `frontend/index.html` هو المفتاح العام (publishable) الذي صُمم ليكون في المتصفح، والحماية الفعلية تتم بسياسات RLS على الخادم. مفاتيح الإشعارات محفوظة في Vault داخل Supabase وليست في الكود.

---

# Hook — Multi-vendor marketplace for Gaza (English)

**Graduation project — Group G02.** Leader: Ahmad. Members: Louay Akasha, Malak Abu Sultan.

Hook is an Arabic, right-to-left web marketplace for the Gaza Strip with four roles in one account: customer, merchant, courier and admin. Customers order from many stores and pay up front through the Jawwal Pay wallet (no cash on delivery). Couriers bid on delivery price and time, and the customer picks the best bid or a cheaper consolidated delivery. Prices, offers and commission are computed on the server, and every table is protected by Row Level Security.

**Contents**

- `frontend/index.html`: the real app, a single HTML/CSS/JS file using Supabase.
- `preview-demo.html`: an offline preview with sample data and one-tap role login.
- `supabase/migrations/`: 61 ordered SQL migrations (33 tables, RLS policies, RPCs such as `place_order`, tests).
- `supabase/functions/push/`: Edge Function that sends Web Push notifications.
- `Team-Work.docx`: each member's contributions.

**Stack:** vanilla HTML/CSS/JS, Supabase (Postgres, Auth, Storage, Realtime, Edge Functions), Netlify hosting.

**Run:** open `preview-demo.html` for the offline preview, or serve `frontend/index.html` (live at https://hook-souq.netlify.app). To rebuild the backend, run the files in `supabase/migrations` in name order on a new Supabase project and put its URL and publishable key at the top of the frontend script.

**Security:** no passwords or secret keys are included. The key in the frontend is Supabase's publishable key, which is meant to be public; access is enforced server-side by RLS. Push keys live in Supabase Vault.
