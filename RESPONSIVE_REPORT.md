# گزارش واکنش‌گرایی — Umbrella-VPN — 2026-12-28

## ۱. خلاصه
- وضعیت کلی: پاس با استثنا
- محدوده: اپ Android و اپ Windows (Flutter/Dart، فارسی RTL) و صفحه پرداخت `Telegram-BOT/Pay.php`. بات تلگرام رابط گرافیکی ندارد. بخش `.github` و فایل‌های ریشه در این اجرا دست نخوردند (عامل دیگری هم‌زمان روی آن‌ها کار می‌کرد).
- تعارض ثبت‌شده: پرامپت Responsive Autopilot می‌گوید commit/push خودکار انجام نشود، اما دستور صریح کاربر پوش روی همان برنچ `arena/5cc3937d-umbrella-vpn` است؛ طبق اولویت‌بندی بخش ۱.۱ پرامپت، دستور کاربر اجرا شد.

## ۲. محیط و پروژه
- Flutter 3.50.4 (stable) و PHP 8.3.6 روی لینوکس؛ تست‌ها روی کپی پروژه در `/tmp` اجرا شدند تا درخت کاری آلوده نشود.
- اجرا: `flutter pub get` سپس `flutter test test/responsive_promo_layout_test.dart test/responsive_layout_sweep_test.dart` در هر اپ؛ `php -l Telegram-BOT/Pay.php` و `php Telegram-BOT/Tests/Pay-Page-Test.php`.

## ۳. خط مبنا و منابع
- تست‌های موجود قبل از تغییر: `responsive_promo_layout_test.dart` در هر دو اپ (۳۲۰ تا ۱۹۲۰، مقیاس متن ۱ و ۲) و `responsive_desktop_test.dart` در Windows (۸۰۰×۴۸۰ تا ۲۵۶۰×۱۴۴۰، مقیاس ۱ تا ۲).
- پژوهش وب لازم نشد؛ الگوهای بومی Flutter و توکن‌های خود پروژه استفاده شد.

## ۴. اندازه‌های استخراج‌شده از پروژه
| توکن / breakpoint | مقدار | منبع و دلیل |
|---|---|---|
| breakpointPhone / Nav / NavWide (Android) | 600 / 840 / 1120 | توکن موجود `AppMetrics` در `Android/lib/core/theme.dart` |
| breakpointCompact / Grid / Columns (Android) | 520 / 640 / 720 | توکن موجود پروژه |
| breakpointNav / NavWide (Windows) | 1200 / 1440 | توکن موجود `Windows/lib/core/theme.dart` |
| breakpointCompact / Grid / Columns (Windows) | 560 / 720 / 820 | توکن موجود پروژه |
| maxContentWidth | 1180 | سقف محتوای موجود شل؛ به landing و login هر دو اپ تعمیم یافت |
| dialogMaxWidth / dialogMaxHeight | 560 / 620 | توکن موجود؛ سقف ارتفاع دیالوگ‌ها نسبت به viewport شد |
| minTouchTarget (Android، جدید) | 48 | کف استاندارد هدف لمسی اندروید؛ `controlHeightSmall` و `navItemHeight` از ۴۴ به آن وصل شدند |
| حداقل پنجره Windows | 800×480 منطقی | مقدار موجود در Dart؛ کف فیزیکی runner از 1080×700 به 800×480 هم‌تراز شد |

## ۵. پوشش تست
| صفحه/حالت | دامنهٔ پیمایش و نقطه‌های گذار | نتیجه | شواهد |
|---|---|---|---|
| کامپوننت‌های مشترک Android | ۱۳ اندازه ۳۲۰×۴۸۰ تا ۳۴۴۰×۱۴۴۰، مقیاس متن ۱ و ۲ | پاس | `responsive_layout_sweep_test.dart` جدید |
| نوار و دیالوگ اعلان Android | ۳۲۰ تا ۱۹۲۰، مقیاس ۱ و ۲ | پاس | تست موجود، مجموع ۶۶ تست Android پاس |
| کامپوننت‌های مشترک و صفحات Windows | همان پیمایش نوشته شد | اجرا نشد | تست Windows روی لینوکس به‌علت نبود GTK/X11 برای hook بومی `cnativeapi` اجرا نمی‌شود؛ `flutter analyze` بدون error/warning بود (فقط infoهای deprecation) |
| صفحه پرداخت Pay.php | بررسی ایستا + `php -l` + تست موجود | پاس | Pay-Page-Test: ‏۱۷ بررسی پاس |

## ۶. پوشش المان‌ها
- انواع المان بررسی‌شده: هدر صفحه و بخش، دکمه اصلی و آیکونی، فیلد انتخاب، حالت خالی، دیالوگ و شیت، ناوبری پایین و ریل، TitleBar، toast، چیپ و pill، ردیف تنظیمات، تب، کارت آمار، فیلد OTP و صفحه پرداخت وب.
- تست خودکار اجراشده روی کامپوننت‌های مشترک و اعلان Android؛ بقیه ممیزی ایستا شدند و در Windows تست نوشته‌شده ولی اجراشده نیست.

## ۷. مشکلات و اصلاحات (خلاصه؛ جزئیات در گزارش چت)
| شدت | مشکل | اصلاح |
|---|---|---|
| P0 | حداقل پنجره Windows در runner ‏1080×700 فیزیکی بود و split-screen را می‌بست | هم‌تراز با حداقل منطقی 800×480 |
| P1 | مرکز صفحه اتصال Android با FittedBox کوچک می‌شد | اسکرول داخلی با minHeight |
| P1 | دیالوگ‌های بدون اسکرول داخلی در هر دو اپ (۱۳ مورد Android و ۸ مورد Windows) | `scrollable: true` / محتوای اسکرول‌پذیر و سقف ارتفاع viewport |
| P1 | دیالوگ سپر امنیتی و انتخاب برنامه در ارتفاع کم سرریز می‌کرد | انتقال بخش ثابت به اسکرول، سقف ارتفاع نسبی |
| P1 | هدر ثابت صفحات حساب/دستگاه/تنظیمات در ارتفاع کوتاه سرریز می‌شد | هدر اسکرول‌پذیر در ارتفاع فشرده |
| P1 | landing و login در ultrawide بی‌سقف کش می‌آمدند | سقف `maxContentWidth` و مرکزچینی |
| P1 | TitleBar و هدر اتصال Windows در عرض کم متن را ریز/خفه می‌کردند | پنهان شدن نام برنامه در عرض کم، ellipsis، Wrap |
| P1 | `Flexible(flex: 0)` در SectionHeader و ردیف تنظیمات Android سرریز واقعی می‌داد (با تست جدید پیدا شد) | `Flexible` واقعی؛ در Windows هم trailing انعطاف‌پذیر شد |
| P2 | FittedBoxهای متنی در هر دو اپ متن را ناخوانا می‌کردند | حذف و شکست متن؛ فقط برچسب داخل حلقه درصد ماند |
| P2 | ارتفاع ثابت دور دکمه‌ها برچسب دوسطری را می‌برید | `ConstrainedBox(minHeight: …)` |
| P2 | OTP در عرض ۳۲۰ و مقیاس ۲ جا نمی‌شد | اندازه فونت و فاصله حروف از عرض واقعی فیلد |
| P2 | toast بدون حاشیه و سقف ارتفاع | حاشیه و سقف ۷۰ تا ۸۰٪ viewport با اسکرول |
| P3 | هدف‌های لمسی/کلیک ۲۲ تا ۴۴px | حداقل ۴۴ تا ۴۸ با حفظ ظاهر |
| P2 | Pay.php: `overflow-x:hidden` سرریز تزئین پس‌زمینه را پنهان می‌کرد | علت ریشه‌ای رفع شد (`inset:0`)، safe-area، هدف لمسی لینک، حالت ارتفاع کم، فونت سیال rem+vw |

## ۸. استثناها و محدودیت‌ها
- تست‌های Windows روی این محیط لینوکسی اجرا نشدند (نبود GTK/X11 برای hook بومی)؛ روی Windows یا CI ویندوزی باید `flutter test` اجرا شود. تحلیل ایستا (`flutter analyze`) بدون error/warning بود.
- بیلد Android/Windows و تست روی دستگاه واقعی انجام نشد؛ منوی انتخاب در لبه صفحه، دیالوگ تلگرام در landscape و صفحه اتصال در ارتفاع خیلی کم با مقیاس متن ۲ نیازمند بازبینی چشمی روی دستگاه‌اند.
- ادعای «کاملاً ریسپانسیو» نمی‌شود؛ پوشش اجراشده همان جدول بخش ۵ است.

## ۹. تغییرات
- Android: ‏۲۲ فایل UI/theme + تست sweep جدید + به‌روزرسانی `test/RESPONSIVE_TESTS.md`
- Windows: ‏۲۰ فایل UI + `windows/runner/win32_window.cpp` + تست sweep جدید + به‌روزرسانی `test/RESPONSIVE_TESTS.md`
- `Telegram-BOT/Pay.php`، `RESPONSIVE_STATE.md` و همین گزارش
- وابستگی جدیدی اضافه نشد.

## ۱۰. دستورهای بازتولید
```
cd Android && flutter pub get && flutter test test/responsive_promo_layout_test.dart test/responsive_layout_sweep_test.dart
cd Windows && flutter pub get && flutter test test/responsive_promo_layout_test.dart test/responsive_layout_sweep_test.dart test/responsive_desktop_test.dart
php -l Telegram-BOT/Pay.php && php Telegram-BOT/Tests/Pay-Page-Test.php
```
