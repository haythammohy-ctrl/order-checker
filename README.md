# مراجع الأوردر (Supabase + Flutter) — نموذج تجريبي

ببيانات **تجريبية** بس. ما تحطش بيانات حقيقية قبل موافقة الأمن/IT.

## الفكرة
- Requested: من التصدير الأول (كله Open).
- Picked: من التصدير التاني، السطور اللي Work status بتاعها Closed (بنعتبرها اتبكت بالكمية كاملة).
- Packed: عدّ الـ Checker من التطبيق.
- المتوقع عند الـ Checker = Picked، ولو السطر لسه ما اتبكش = Requested.

## الملفات
- `supabase/schema.sql` الجداول والدوال (بتتشغل مرة واحدة في Supabase).
- `tools/import_export.py` رفع تصدير Dynamics.
- `app_build/lib/` المصدر الوحيد المعتمد لكود تطبيق Flutter، و`app/lib/` نسخة تشغيل مطابقة له.

## النسخة 2 (الفروع، البالتات، العدّ على مرات، NOT FOUND / DAMAGE، قفل الأوردر)
ترتيب التشغيل بعد الملفات القديمة (schema, migration_items, migration_users):
1. Supabase SQL Editor: شغّل `supabase/migration_v2.sql`.
2. أسماء الفروع: تُرفع من شاشة "البيانات" داخل التطبيق (CSV بعمودين ST و Store) بصلاحية الأدمن عبر `app_import_branches`.
3. SSMS: شغّل `tools/archive_schema.sql` من جديد (بيضيف جداول البالتات والأحداث، وآمن لو اتشغّل قبل كده).
4. التطبيق: عدّل مباشرة في `app_build/lib/` ثم انسخ `app_build\lib\*.dart` فوق `app\lib\` (العكس قديم وتم إلغاؤه حتى لا تضيع تعديلات v6).

قواعد العدّ: كل SKU يظهر مرة واحدة حتى لو تكرر في سطور Dynamics، والعدّ أعمى (التطبيق مبيعرفش المتوقع). المتاح = مجموع المتوقع − المعدود − DAMAGE. أي إدخال أكبر منه بيترفض.
أقل من المتاح بيطلب تقسيم الناقص بين NOT FOUND و DAMAGE. الكمية اللي بتتلاقى بعدين (على أي بالتة) بتمسح NOT FOUND الأول.
القفل بيفك بعد 10 دقايق من غير نشاط. السيرفر هو المرجع النهائي للتحقق؛ إذا انقطع الاتصال وقت التأكيد تُحفظ العملية محليًا وتُعاد مزامنتها عند عودة الشبكة باستخدام `tx_id` لمنع تكرار العدّ. يظل العمل بحاجة لاتصال لاعتماد العملية على السيرفر.

## النسخة 3 (شاشة البيانات للأدمن)
1. Supabase SQL Editor: شغّل `supabase/migration_v3.sql` (آمن لو اتشغّل أكتر من مرة).
2. التطبيق بقى فيه أيقونة "البيانات" (للأدمن بس) جنب المستخدمين: رفع Requested / Picked (xlsx) والفروع (CSV بعمودين ST و Store) مع معاينة قبل التأكيد، وتصدير تقرير السطور وسجل الخطوات CSV، وحالة حجم القاعدة وآخر أرشفة.
3. الأرشفة تفضل بالسكريبت على الجهاز، وبتسجّل آخر تشغيل عشان يظهر في الشاشة.

## النسخة 4 (تجميع الصنف واعتماد المشرف وحماية الأرشفة)
1. بعد التأكد من حالة قاعدة البيانات، شغّل `supabase/migration_v4.sql` بعد كل الترقيات السابقة.
2. بطاقة الفحص أصبحت لكل SKU مرة واحدة داخل الـ Work ID؛ تجمع العدّ والنواقص على سطور Dynamics المتكررة، وتظل الكمية المتوقعة مخفية. السيرفر يوزع التسجيل على السطور الأصلية بترتيب رقم السطر لأغراض التتبع فقط، بدون الاعتماد على الموقع.
3. Requested لازم يكون Open وبكميات صحيحة موجبة. الملف يُرفض إذا احتوى بيانات غير صالحة أو سطور Dynamics مكررة.
4. Picked يجب أن يحتوي كل سطور كل Work ID. يمكن تحديثه دوريًا؛ التغيير بعد العدّ يُسجل في الأحداث، ويُرفض إذا خفّض الكمية عن ما تم عده أو تصنيفه.
5. إعادة رفع Requested مطابقة مسموحة للاستكمال بعد انقطاع، لكن تغيير بيانات السطر المحفوظ يُرفض.
6. بعد اكتمال العدّ، يفتح المدير الطلب من قائمة "الكل" ويعتمده من بطاقة الفحص. الاعتماد يغلق البالتات ويمنع تحديث Picked لاحقًا؛ لذلك يجب إنهاء تحديثات Dynamics أولًا.
7. سكريبت الأرشفة يتخطى الطلب غير المكتمل أو غير المعتمد أو ذي قفل مراجعة نشط، ويعيد التحقق من البيانات قبل الحذف.

## النسخة 5 (صور الأصناف)
1. بعد تطبيق `migration_v4.sql`، شغّل `supabase/migration_v5.sql` لإضافة رابط الصورة وإظهاره في منتصف بطاقة الصنف.
2. جهّز ملف XLSX أو CSV بالأعمدة `Item number`, `Bar code`, `Description`, `Image Url`. يقبل السكريبت تكرار الصنف لأكثر من باركود؛ ويجب أن تتطابق روابط الصورة لنفس الصنف.
3. روابط الصور يجب أن تكون مباشرة، عامة، وHTTPS. إذا كان الرابط لا يسمح بعرض الصور من نطاق التطبيق (CORS)، فلن تظهر في نسخة الويب. اجعل Item number وBar code نصًا في Excel حتى لا تضيع الأصفار في بداية القيم.
4. للرفع المحلي، يشغّل السكريبت طلبًا لرابط المشروع والمفتاح العام وPIN المدير؛ الإدخالات السرية مخفية. لا ترسلها أو تضفها إلى التطبيق أو الشيت. الدالة تتحقق من PIN المدير قبل القبول.

## النسخة 6 (التقارير والبالتات وإدارة المستخدمين)
شغّل `supabase/migration_v6.sql` في Supabase SQL Editor بعد الترحيلات السابقة. يضيف دوال التقرير وتفاصيل البالتات وتعديل/تعطيل المستخدم. إذا ظهرت رسالة أن دالة مستخدم غير موجودة، تأكد أيضًا من تشغيل `supabase/migration_users.sql`؛ لا تعِد تشغيل `migration_v2.sql` على قاعدة مستخدمة.

**مهم:** لا تعِد تشغيل `migration_v2.sql` على قاعدة مستخدمة؛ فهو يمسح سجلات العدّ القديمة.

في تقارير التطبيق، جداول إجماليات البالتات وتفاصيلها وتقرير الطلب وفاتورة النواقص/التالف تدعم الفرز بالضغط على عنوان العمود، والتصفية متعددة القيم من أيقونة الفلتر. التصدير والطباعة يعكسان ترتيب الصفوف والتصفية الحالية. تفاصيل البالتات تظهر بالترتيب: Pallet, Status, Line, SKU, Barcode, Description, Requested, Picked, Packed, Shortage، بدون تقسيم صفحات.

## Hotfix 4.5 (migration v11)
بعد تشغيل كل الترحيلات الحالية حتى `supabase/migration_v10_batch4.sql`، شغّل `supabase/migration_v11_hotfix45.sql` مرة واحدة في Supabase SQL Editor، ثم حدّث التطبيق. يصلح الترحيل تحديد محاولات الدخول لكل جهاز داخل عنوان الشبكة، ويمنع إرجاع Requested / Picked / Shortage للمراجع عبر RPC التقارير، ويضيف معاينة تعارض ملكية الباركود واعتماد المشرف قبل النقل.

يتحقق الرفع مرة أخرى من مالك الباركود داخل معاملة قاعدة البيانات؛ إذا تغيرت الملكية بعد المعاينة يُرفض الجزء. فحص تفرد PIN متسلسل بقفل transaction لأن bcrypt يستخدم salt مختلفًا لكل مستخدم، فلا يصلح وضع UNIQUE على bcrypt hash. دالة `archive_delete_work` لا تعمل تلقائيًا عند تشغيل migration؛ يستدعيها سكريبت الأرشفة فقط بعد نسخ SQL Server والتحقق من snapshot والاكتمال والقفل.

إذا ظهر في سجل الدخول `column reference "id" is ambiguous`، شغّل `supabase/migration_v14_login_rpc_fix.sql` بعد v11. هذا الترحيل يصلح استعلام تسجيل الدخول فقط؛ لا تعِد تشغيل v11 على قاعدة وصلّت إلى v12 أو v13 لأنه يعيد تعريف دالة الأرشفة بإصدار أقدم.

لا تشغّل الأرشفة مباشرة بعد الترقية على بيانات الإنتاج قبل تجربة `--dry-run` ثم `--keep-supabase` ومراجعة SQL Server. لا تستدعِ `archive_delete_work` يدويًا.

## الدفعة 5 (ميزات المخزن واللوجستيك)
بعد تشغيل Hotfix 4.5، شغّل `supabase/migration_v12_batch5.sql` مرة واحدة، ثم حدّث ملفات التطبيق. يضيف التراجع عن آخر حركة عدّ بقيود عكسية سالبة في الـledger، وإعادة فتح آخر بالتة (للمراجع خلال 5 دقائق، وللمدير دون مهلة)، وتسجيل حوادث Over-Pick وMis-Pick.

تظهر حالة Pick والباركود على كارت العدّ فقط؛ لا يعرض الكارت Location ولا يرتب الأصناف حسبه. وضع `+1 per scan` والزيادات السريعة وشريط محتويات البالتة الحالي مدمجة في واجهة قابلة للتمرير على الشاشات الصغيرة.

قبل استئناف الأرشفة، شغّل `tools/archive_schema.sql` لتجهيز حقول reversal وجدول حوادث المسح في SQL Server. الترحيل v12 يحدّث `archive_delete_work` ليتحقق من عدد الحوادث المنقولة قبل حذفها؛ استخدم نسخة `tools/archive_to_sqlserver.py` المحدّثة معها.

## الدفعة 6 — الجزء الأول (الواجهة والتقارير)
بعد تشغيل `migration_v12_batch5.sql`، شغّل `supabase/migration_v13_batch6_part1.sql` مرة واحدة في Supabase. يضيف إذن النواقص والتالف، تقارير إنتاجية المراجعين حسب الورديات المحددة (08:00–16:00، 16:00–00:00، 00:00–08:00 بتوقيت `Africa/Cairo`)، وأدلة صور التلف. التقرير وعمليات الأرشفة المحدّثة تتطلب هذا الترحيل.

تحديث SQL Server قبل الأرشفة: شغّل `tools/archive_schema.sql` المحدّث لإضافة `archive_damage_photos`، ثم استخدم `tools/archive_to_sqlserver.py` المحدّث. لا تحذف بيانات Supabase قبل مراجعة النسخة المؤرشفة؛ الحذف الذري يتحقق من عدد صور التلف ضمن بقية الجداول.

يتضمن التطبيق وضعًا داكنًا من درج الإعدادات، وتحسينات للألوان والتنبيهات، وترجمة واجهة التقارير، وملصق LPN قابلًا للطباعة، وإرفاق صور التلف مع السبب، وطابورًا محليًا للعمليات التي فشل إرسالها مؤقتًا. يستخدم الطابور SQLite على Android وWindows، ويستعيد العمليات التي كانت قيد الإرسال بعد الإغلاق المفاجئ؛ على الويب يستخدم تخزينًا محليًا متوافقًا مع المتصفح. مصدر Flutter المعتمد هو `app_build/lib/`؛ انسخ محتواه إلى `app/lib/` بعد التعديل. لا تعرض بطاقة العدّ Location؛ يظهر الموقع في إذن النواقص فقط.

بعد تطبيق `migration_v15_blind_count_privacy.sql`، شغّل `supabase/migration_v16_order_pagination.sql` لتفعيل التحميل التدريجي لقائمة الطلبات بترتيب ثابت. تحديث القائمة الدوري يعمل فقط عندما تكون الشاشة ظاهرة والتطبيق في المقدمة. إذا تعذّر التحقق من القفل بسبب انقطاع الشبكة يظهر تنبيه ويستمر العدّ؛ أما إذا أكد الخادم فقدان القفل فتُغلق شاشة الطلب. عمليات Offline التي يرفضها الخادم منطقيًا تُحفظ كـ`failed` مع السبب ولا يعاد إرسالها تلقائيًا؛ يمكن مراجعة أسبابها من قائمة بطاقة الطلب.

## خطوات التشغيل

### 1) Supabase
1. اعمل مشروع مجاني على supabase.com.
2. SQL Editor: الصق محتوى `supabase/schema.sql` وشغّله.
3. اعمل Checker تجريبي (آخر الملف فيه مثال `insert`): غيّر الاسم والـ PIN وشغّله.
4. Project Settings > API: استخدم `Project URL` و`publishable/anon key` في التطبيق. مفتاح `service_role` للسكريبت على الجهاز فقط؛ لا تضعه في التطبيق ولا تشاركه.

### 2) رفع التصدير
```powershell
$env:SUPABASE_URL = "https://xxxx.supabase.co"
$env:SUPABASE_ANON_KEY = "<publishable/anon key>"
$env:SUPABASE_ADMIN_PIN = "<PIN مدير>"
python tools\import_export.py requested  C:\path\first_export.xlsx --dry-run   # معاينة
python tools\import_export.py requested  C:\path\first_export.xlsx
# بعد البيك:
python tools\import_export.py picked     C:\path\second_export.xlsx
```

### رفع كتالوج الأصناف والصور محليًا
```powershell
python tools\import_items.py C:\path\catalog.xlsx --dry-run
python tools\import_items.py C:\path\catalog.xlsx  # يطلب الرابط والمفتاح وPIN المدير إن لم تكونا موجودة
```

### 3) التطبيق (Android)
1. ثبّت Flutter SDK و Android Studio (للـ Android SDK)، وشغّل `flutter doctor`.
2. أنشئ المشروع وانسخ الكود:
```powershell
flutter create --platforms=android order_checker
cd order_checker
flutter pub add supabase_flutter mobile_scanner shared_preferences
# انسخ app\lib\*.dart فوق order_checker\lib\
```
3. في `android/app/src/main/AndroidManifest.xml` أضف قبل `<application`:
   `<uses-permission android:name="android.permission.CAMERA"/>`
   `<uses-permission android:name="android.permission.INTERNET"/>`
4. افتح `lib/config.dart` وحط الـ URL والـ anon key.
5. وصّل موبايل Android (USB debugging) وشغّل `flutter run`. للتوزيع: `flutter build apk` والملف في `build/app/outputs/flutter-apk/`.

### نسخ التوزيع للموبايل وWindows
التطبيق له مصدر واحد في `app_build/`، لكن يمكن بناء نسختين منفصلتين:

1. **Android APK:** ثبّت Android Studio وAndroid SDK، ثم من PowerShell:
   ```powershell
   cd C:\Users\HaythamMohyEldin\order-checker\app_build
   $flutter = "C:\Users\HaythamMohyEldin\flutter\bin\flutter.bat"
   & $flutter build apk --release
   ```
   الناتج: `build\app\outputs\flutter-apk\app-release.apk`.
2. **Windows desktop:** ثبّت Visual Studio مع workload باسم **Desktop development with C++** (يشمل MSVC وCMake وWindows SDK)، ثم:
   ```powershell
   cd C:\Users\HaythamMohyEldin\order-checker\app_build
   $flutter = "C:\Users\HaythamMohyEldin\flutter\bin\flutter.bat"
   & $flutter build windows --release
   ```
   الناتج: `build\windows\x64\runner\Release\`. وزّع المجلد كاملًا، وليس ملف EXE وحده.

المراجع: إذا لم تتوفر أذونات إنشاء الروابط الرمزية، فعّل Windows Developer Mode. يستخدم إصدار Windows قارئ باركود USB/لوحة المفاتيح؛ المسح بالكاميرا يظل متاحًا على Android والويب.

## الأرشفة الأسبوعية (Supabase ← SQL Server)
عشان الباقة المجانية (500 MB) ما تتملاش: بنأرشف الطلبات المكتملة والمعتمدة من المدير، والأقدم من 7 أيام، لـ SQL Server ونمسحها من Supabase. الطلب غير المكتمل أو غير المعتمد أو الذي عليه قفل مراجعة يتخطاه السكريبت.
1. في SSMS شغّل `tools/archive_schema.sql` (بيعمل جداول `archive_*` في قاعدة QC، ومش بيلمس `Sheet1$`).
2. `pip install pyodbc`، وتأكد إن **ODBC Driver 18 for SQL Server** مثبّت (لو لا، نزّله من Microsoft). لو عندك Driver 17 غيّر الاسم في `SQL_CONN`.
3. حط المتغيرات على حسابك (مرة واحدة) ثم افتح PowerShell جديد:
```powershell
[Environment]::SetEnvironmentVariable("SUPABASE_URL","https://xxxx.supabase.co","User")
[Environment]::SetEnvironmentVariable("SUPABASE_SERVICE_KEY","<service_role key>","User")
```
4. **جرّب الأول من غير مسح:**
```powershell
python tools\archive_to_sqlserver.py --dry-run          # يقرأ ويعرض بس
python tools\archive_to_sqlserver.py --keep-supabase    # يكتب في SQL Server ومايمسحش
```
   وراجع الجداول في SSMS، وبعدها شغّله عادي.
5. للجدولة الأسبوعية: `tools\schedule_archive.ps1` (افتراضي كل أحد 03:00). السجل في `tools\archive.log`.

ضمانات الأمان: لكل أوردر بنكتب في SQL Server جوه Transaction، نتأكد إن العدد مطابق، ونعيد التحقق من السطور وسجل النشاط والقفل قبل الحذف من Supabase. لو فشل أوردر بيفضل في Supabase.
حدود: الجهاز لازم يكون شغال (المهمة المفوّتة بتشتغل أول ما يفتح). الأرشفة لا تنفذ اعتمادًا على العمر وحده.

## حدود لازم تعرفها
- الكود يحتاج تجربة تشغيل فعلية على مشروع Supabase وHoneywell قبل الاستخدام؛ لم يتم اختبار الاتصال بقاعدة حقيقية هنا.
- الباركود يمكن أن يكون SKU أو باركودًا مربوطًا بالصنف في جدول `item_barcodes`.
- محاولات الدخول محدودة لكل حساب/جهاز وفق إعدادات Hotfix 4.5؛ لا تعتمد على ذلك بديلًا عن سياسات كلمات المرور ومراقبة الدخول.
- مفيش Backup تلقائي في الباقة المجانية.
- لا يُحفظ PIN على الجهاز، ويلزم تسجيل الدخول عند إعادة تشغيل التطبيق. عمليات التأكيد التي فشل إرسالها مؤقتًا تبقى محليًا حتى تنجح مزامنتها؛ لا يُعدّ ذلك تشغيلًا كاملًا Offline لأن التحقق النهائي يتم على الخادم.
