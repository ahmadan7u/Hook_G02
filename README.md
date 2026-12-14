<div align="center">

<img src="docs/banner.svg" alt="Hook · هوك" width="100%"/>

<br/>

![HTML5](https://img.shields.io/badge/HTML5-E34F26?style=for-the-badge&logo=html5&logoColor=white)
![JavaScript](https://img.shields.io/badge/JavaScript-F7DF1E?style=for-the-badge&logo=javascript&logoColor=black)
![Supabase](https://img.shields.io/badge/Supabase-3ECF8E?style=for-the-badge&logo=supabase&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-4169E1?style=for-the-badge&logo=postgresql&logoColor=white)
![Netlify](https://img.shields.io/badge/Netlify-00C7B7?style=for-the-badge&logo=netlify&logoColor=white)

**منصة ويب عربية تجمع متاجر غزة في مكان واحد: طلب، دفع مسبق، وتوصيل بمزايدة السائقين.**

[الموقع المباشر](https://hook-souq.netlify.app) · [نسخة المعاينة](preview-demo.html) · [قاعدة البيانات](supabase/migrations)

</div>

---

<div dir="rtl">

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

## أهم المميزات

| | |
|---|---|
| **دفع مسبق** | عبر محفظة جوال باي، بدون دفع عند الاستلام |
| **مزايدة التوصيل** | السائقون يقدّمون سعراً ووقتاً، والزبون يختار، مع خيار توصيل مجمّع أرخص |
| **أمان من الخادم** | الأسعار والعمولة والعروض تُحسب على الخادم، وكل الجداول محمية بـ RLS |
| **محادثة وإشعارات** | دردشة بين الزبون والتاجر والسائق، دعم فني، وإشعارات فورية |

## محتوى المستودع

| المسار | المحتوى |
|---|---|
| `frontend/index.html` | التطبيق الفعلي، متصل بـ Supabase |
| `preview-demo.html` | معاينة تعمل بدون إنترنت ببيانات تجريبية |
| `supabase/migrations/` | 61 ملف SQL تبني 33 جدولاً مع الصلاحيات والدوال |
| `supabase/functions/push/` | دالة الإشعارات الفورية |
| `Team-Work.docx` | مساهمات أعضاء الفريق |

## التشغيل

1. **المعاينة:** افتح `preview-demo.html` واختر الدور من أسفل شاشة الدخول.
2. **التطبيق:** افتح الموقع المباشر وأنشئ حساباً بالبريد.
3. **من الصفر:** نفّذ ملفات `supabase/migrations` بالترتيب على مشروع Supabase جديد، وضع رابطه ومفتاحه العام في أعلى `frontend/index.html`.

## الفريق · المجموعة G02

| الاسم | الدور |
|---|---|
| أحمد النونو | قائد المجموعة |
| لؤي عكاشة | عضو |
| ملك أبو سلطان | عضو |

> **ملاحظة أمان:** لا يحتوي المستودع على كلمات مرور أو مفاتيح سرية. المفتاح في الواجهة هو المفتاح العام (publishable) المصمم للمتصفح، والحماية الفعلية بسياسات RLS على الخادم.

</div>

---

<details>
<summary><b>English</b></summary>

**Hook** is an Arabic, right-to-left multi-vendor marketplace for the Gaza Strip, built as the graduation project of Group G02 (Ahmad Al-Nono, Louay Akasha, Malak Abu Sultan). One app serves four roles: customer, merchant, courier and admin. Customers pay up front with the Jawwal Pay wallet, couriers bid on delivery price and time, and all pricing, offers and commission are computed on the server with Row Level Security on every table.

Stack: vanilla HTML/CSS/JS frontend, Supabase (PostgreSQL, Auth, Storage, Realtime, Edge Functions), hosted on Netlify. Open `preview-demo.html` for an offline demo, or apply `supabase/migrations` in order to rebuild the database.

</details>
