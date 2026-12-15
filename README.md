<div align="center">

<img src="docs/banner.svg" alt="Hook · هوك" width="100%"/>

<br/>

![HTML5](https://img.shields.io/badge/HTML5-E34F26?style=for-the-badge&logo=html5&logoColor=white)
![JavaScript](https://img.shields.io/badge/JavaScript-F7DF1E?style=for-the-badge&logo=javascript&logoColor=black)
![PWA](https://img.shields.io/badge/PWA-5A0FC8?style=for-the-badge&logo=pwa&logoColor=white)
![Supabase](https://img.shields.io/badge/Supabase-3ECF8E?style=for-the-badge&logo=supabase&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-4169E1?style=for-the-badge&logo=postgresql&logoColor=white)
![Cloudflare Pages](https://img.shields.io/badge/Cloudflare_Pages-F38020?style=for-the-badge&logo=cloudflarepages&logoColor=white)

**سوق رقمي محلي واحد يجمع متاجر المدينة: سلة لعدة متاجر، دفع مسبق موثّق، وتوصيل يتنافس عليه السائقون.**

[الموقع المباشر](https://hook-souq.pages.dev) · [الإطار النظري PDF](docs/framework/Hook-G02-الإطار-النظري.pdf) · [نسخة المعاينة](preview-demo.html) · [قاعدة البيانات](supabase/migrations)

</div>

---

<div dir="rtl">

## Hook بالأرقام

| 33 | 112 | 77 | 20 | 20 / 20 |
|:---:|:---:|:---:|:---:|:---:|
| جدولاً، كلها محمية بـ RLS | دالة على الخادم | سياسة أمان | مشغّلاً تلقائياً | اختباراً ناجحاً |

## المشكلة والحل

كل متجر محلي في صفحة منفصلة على مواقع التواصل، والسعر والتوصيل والدفع تُتفق عليها في الرسائل الخاصة، فتضيع حقوق الزبون والتاجر معاً. **لا يوجد مكان واحد موثوق يجمع المتاجر ويضبط الطلب والدفع والتوصيل من البداية للنهاية.**

Hook هو هذا المكان: تطبيق ويب تقدّمي (PWA) يُثبَّت على الجوال، بالعربية والإنجليزية، ونسخة للحاسوب.

| المشكلة | كيف يحلّها Hook |
|---|---|
| تشتّت المتاجر | سوق واحد بـ 33 تصنيفاً، وبحث موحّد في المتاجر والمنتجات |
| طلبات وهمية والدفع عند الاستلام | دفع مسبق كامل بجوال باي برقم عملية يراجعه المسؤول، أو من رصيد Hook |
| عشوائية التوصيل | **توصيل خاص · أسرع** بعروض أسعار من السائقين، أو **تجميعة · أرخص** برسوم ثابتة لكل منطقة |
| ضياع الحقوق | سجل كامل لكل طلب، واسترداد تلقائي إذا نفد صنف بعد الدفع، وتقييم بعد التسليم |
| ضعف أدوات التاجر | لوحة للمنتجات والعروض والأقسام والأرباح، ولا عمولة أول 30 يوماً ثم 10% |

## أربعة أدوار في تطبيق واحد

<img src="docs/roles.svg" alt="الزبون، التاجر، السائق، المدير" width="100%"/>

## من داخل التطبيق

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/login.png" width="160"/><br/><b>الدخول</b></td>
    <td align="center"><img src="docs/screenshots/customer.png" width="160"/><br/><b>الزبون</b></td>
    <td align="center"><img src="docs/screenshots/merchant.png" width="160"/><br/><b>التاجر</b></td>
    <td align="center"><img src="docs/screenshots/courier.png" width="160"/><br/><b>السائق</b></td>
    <td align="center"><img src="docs/screenshots/admin.png" width="160"/><br/><b>المدير</b></td>
  </tr>
</table>

<sub>الصور من نسخة المعاينة ببيانات تجريبية.</sub>

<details>
<summary><b>لقطات من النسخة المنشورة على الجوال والحاسوب</b></summary>
<br/>
<table>
  <tr>
    <td align="center"><img src="docs/screenshots/live-product.jpg" width="200"/><br/><b>صفحة المنتج</b></td>
    <td align="center"><img src="docs/screenshots/live-cart.jpg" width="200"/><br/><b>السلة</b></td>
    <td align="center"><img src="docs/screenshots/live-offers.jpg" width="200"/><br/><b>العروض</b></td>
  </tr>
</table>
<img src="docs/screenshots/live-desktop.jpg" alt="نسخة الحاسوب" width="100%"/>
</details>

## البنية العامة

<img src="docs/diagrams/arch.png" alt="البنية العامة للنظام" width="100%"/>

لا يوجد خادم خاص: منطق العمل الحساس (الأسعار، الدفع، الحالات، توزيع الأرباح) مكتوب كدوال داخل قاعدة البيانات، فالتطبيق لا يرسل أي سعر، والخادم يحسب كل شيء.

## رحلة طلب كاملة

<details>
<summary><b>طلب بتوصيل خاص في 10 خطوات، مع اسم الدالة لكل خطوة</b></summary>
<br/>
<img src="docs/diagrams/flow.png" alt="تسلسل خدمة الطلب" width="100%"/>
</details>

<details>
<summary><b>مخطط حالات الاستخدام</b></summary>
<br/>
<img src="docs/diagrams/usecase.png" alt="مخطط حالات الاستخدام" width="100%"/>
</details>

<details>
<summary><b>مخطط الكيانات والعلاقات (جزءان)</b></summary>
<br/>
<img src="docs/diagrams/er1.png" alt="الكيانات: التجارة الأساسية" width="100%"/>
<img src="docs/diagrams/er2.png" alt="الكيانات: الجداول المساندة" width="100%"/>
</details>

<details>
<summary><b>آلات الحالة: الدفع، تجهيز المتجر، التوصيل</b></summary>
<br/>
<img src="docs/diagrams/states.png" alt="آلات الحالة" width="100%"/>
</details>

## قواعد العمل

<details>
<summary><b>العمولة، مناطق التوصيل، المهام المجدولة، التخزين</b></summary>
<br/>

- **العمولة:** 10% من قيمة منتجات كل متجر، ولا عمولة أول 30 يوماً للمتجر الجديد، ولا عمولة على متجر المنصة.
- **التوصيل التجميعي:** 4 مناطق برسوم 12 و14 و16 و20 شيكل، وتخرج الدفعة يومياً الساعة 16:00.
- **التقييم:** من 1 إلى 5 بعد التسليم، مع نص حتى 500 حرف.
- **برنامج الأختام:** يمنح المتجر أختاماً عند اعتماد الطلب حتى يصل الزبون للمكافأة.

| المهمة المجدولة | التوقيت | الوظيفة |
|---|---|---|
| إنهاء الطلبات | كل دقيقتين | إنهاء الطلبات التي انتهت مهلة دفعها |
| التجميعة | كل 5 دقائق | تنبيه السائقين بموعد دفعة كل منطقة |
| التذكيرات | كل 5 دقائق | تذكير بالدفع واختيار السائق والتقييم |
| النسخ الاحتياطي | يومياً | نسخة احتياطية تُحفظ 7 أيام |

| مخزن الملفات | الوصول | الحد |
|---|---|---|
| products | عام | 3MB |
| docs و rx | خاص | 5MB |
| support | خاص | 3MB |

</details>

## الأمان

- **RLS على كل الجداول الـ 33**، فلا يرى أي مستخدم طلبات أو عناوين أو محفظة غيره.
- **الأسعار والعمولة تُحسب على الخادم** في `place_order`، وأي سعر معدّل من الجهاز يُتجاهل.
- **رقم عملية الدفع لا يُستخدم مرتين**، والطلب غير المدفوع ينتهي بعد 30 دقيقة.
- **تحقق ثنائي (TOTP) للمدير**، ووثائق التوثيق محجوبة عن القراءة العامة، ونسخ احتياطي يومي.

## الاختبارات

<details>
<summary><b>20 حالة اختبار، كلها نجحت</b></summary>
<br/>

| # | الاختبار | النتيجة |
|---|---|---|
| T01 | إنشاء حساب جديد | ملف بدور زبون تلقائياً |
| T03 | إرسال طلب بسعر معدّل من الجهاز | اعتُمد سعر الخادم |
| T05 | حساب العرض والعمولة | خصم العرض وعمولة 10% أو صفر في فترة الإعفاء |
| T06 | تقديم عرض سائق واختياره | إسناد السائق |
| T08 | رقم عملية مستخدم سابقاً | مرفوض |
| T09 | مستخدم عادي يعتمد دفعة | مرفوض |
| T11 | التسليم والتسوية | قيود في محافظ التاجر والسائق |
| T12 | زبون يقرأ بيانات زبون آخر | معزول |
| T15 | مدير بلا تحقق ثنائي | مرفوض |
| T16 | انتهاء مهلة الدفع | الطلب منتهٍ |

القائمة الكاملة في الفصل الخامس من [الإطار النظري](docs/framework/Hook-G02-الإطار-النظري.pdf).
</details>

## التقنيات

| الطبقة | المستخدم |
|---|---|
| الواجهة | HTML5 و CSS3 و JavaScript بدون إطار عمل، تطبيق ويب تقدّمي (PWA) |
| الخادم | Supabase: المصادقة، التخزين، Realtime، Edge Function للإشعارات |
| قاعدة البيانات | PostgreSQL مع دوال PL/pgSQL، و pg_cron للمهام المجدولة |
| الاستضافة | Cloudflare Pages |

## الوثائق

| الملف | المحتوى |
|---|---|
| [الإطار النظري PDF](docs/framework/Hook-G02-الإطار-النظري.pdf) | الفصول الخمسة: الفكرة، التحليل، التصميم، التنفيذ، الاختبار |
| [الإطار النظري Word](docs/framework/Hook-G02-الإطار-النظري.docx) | النسخة القابلة للتعديل |
| [Team-Work.docx](Team-Work.docx) | مساهمات أعضاء الفريق |
| [docs/diagrams](docs/diagrams) | المخططات بدقة عالية |

## محتوى المستودع

| المسار | المحتوى |
|---|---|
| `frontend/index.html` | التطبيق، متصل بـ Supabase |
| `preview-demo.html` | معاينة تعمل بدون إنترنت ببيانات تجريبية |
| `supabase/migrations/` | 61 ملف SQL تبني قاعدة البيانات بالترتيب |
| `supabase/functions/push/` | دالة الإشعارات الفورية |
| `docs/` | الإطار النظري والمخططات والصور |

## التشغيل

1. **المعاينة:** افتح `preview-demo.html` واختر الدور من أسفل شاشة الدخول.
2. **التطبيق:** افتح الموقع المباشر وأنشئ حساباً.
3. **من الصفر:** نفّذ ملفات `supabase/migrations` بالترتيب على مشروع Supabase جديد، وضع رابطه ومفتاحه العام في أعلى `frontend/index.html`.

## الفريق · المجموعة G02

| العضو | الدور |
|---|---|
| **أحمد النونو** | قائد الفريق: الإشراف، تصميم الواجهات، البرمجة وقاعدة البيانات |
| **لؤي عكاشة** | المساعدة في الواجهات والخيارات (Front-end) |
| **ملك أبو سلطان** | البحث: الهدف، متطلبات المستخدم، وطريقة الربح |

> **ملاحظة أمان:** لا يحتوي المستودع على كلمات مرور أو مفاتيح سرية. المفتاح في الواجهة هو المفتاح العام (publishable) المصمم للمتصفح، والحماية الفعلية بسياسات RLS على الخادم.

</div>

---

<details>
<summary><b>English</b></summary>

**Hook** is a local multi-vendor marketplace (PWA, Arabic RTL + English) built as the graduation project of Group G02: Ahmad Al-Nono (lead developer), Louay Akasha, Malak Abu Sultan. Customers order from several stores in one cart and pay up front via the Jawwal Pay wallet or their Hook balance. Delivery is either a private run that couriers bid on, or a cheaper daily batch per zone. All pricing, commission and status changes run as server-side functions on Supabase PostgreSQL: 33 tables with Row Level Security, 112 functions, 77 policies, 20 triggers, 4 scheduled jobs. Hosted on Cloudflare Pages. The full documentation (5 chapters) is in `docs/framework/`.

</details>
