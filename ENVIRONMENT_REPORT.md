# گزارش محیط و واکنش‌گرایی (Responsive Autopilot)

## ۱. محیط شناسایی‌شده
- سیستم‌عامل: Linux (Debian 12 در کانتینر)
- نصب‌شده: Node 22.22.3، npm 10.9.8، Yarn 1.22.22، Python 3.11.2، pip 23.0.1
- نصب‌نشده: PHP، Composer، Flutter، Dart، Java، Gradle، .NET، Chromium، pnpm
- محدودیت شبکه: فقط github.com، codeload.github.com، api.github.com، registry.npmjs.org، pypi.org و files.pythonhosted.org در دسترس هستند. دانلود SDK فلاتر (storage.googleapis.com) و Chromium برای Playwright (CDN) ممکن نیست.
- نتیجه: اجرای Flutter و تست‌های واقعی فقط در CI (GitHub Actions) امکان‌پذیر است. PHP برای لینت و تست ربات از طریق PHP-WASM (npm) در محیط اجرا شد.

## ۲. پلتفرم‌ها
| پلتفرم | نوع | مسیر | روش اجرا |
|---|---|---|---|
| اندروید | Flutter (Dart + Kotlin) | `Android/` | `flutter run` و `flutter test` |
| ویندوز | Flutter desktop | `Windows/` | `flutter run -d windows` و `flutter test` |
| ربات تلگرام | PHP (بدون رابط وب) | `Telegram-BOT/` | `php Telegram-BOT/Tests/*-Test.php` |

پروژهٔ وب (package.json، index.html یا Next/React) در مخزن وجود ندارد. Playwright و تست مرورگر در این پروژه کاربردی ندارد؛ برای Flutter از تست widget با اندازه‌های واقعی استفاده شده است.

## ۳. منابع و تصمیم‌های مبتنی بر آن
- نسخه‌ها: Flutter 3.38.5 (پین‌شده در CI، طبق `android-build.yml` و `windows-draft.yml`).
- منبع رسمی: [docs.flutter.dev/ui/adaptive-responsive](https://docs.flutter.dev/ui/adaptive-responsive) (به‌روز شده ۲۰۲۶-۰۵-۰۵، Flutter 3.50).
  - برداشت: واکنش‌گرایی یعنی جا شدن UI در فضای موجود؛ انطباق یعنی انتخاب چیدمان و ورودی مناسب. این پروژه از قبل `LayoutBuilder`، breakpoint (`breakpointPhone=600`) و padding متغیر دارد (`Android/lib/core/theme.dart`).
- تعارض منابع: پرامپت هدف لمسی ~۴۴px می‌خواهد؛ راهنمای Material ۴۸dp است. تصمیم: ۴۴px، چون حداقل خواسته شده است.

## ۴. تغییرات این اجرا
| فایل | تغییر | دلیل |
|---|---|---|
| `Android/lib/ui/widgets/telegram_channel_dialog.dart` | `PromoBannerBar` بازنویسی شد: دکمهٔ بستن ۴۴px؛ دکمهٔ اقدام حداقل ۴۴px ارتفاع؛ `VisualDensity.standard` به‌جای `compact`؛ زیر ۳۰۰px عرض، دکمهٔ اقدام زیر متن می‌آید (`LayoutBuilder`) | اهداف لمسی ۴۴px؛ جلوگیری از فشرده‌شدن متن تا عرض صفر در ۳۲۰px با متن ۲۰۰٪ |
| `Windows/lib/ui/widgets/telegram_channel_dialog.dart` | همین تغییر (کلاس `PromoBannerBar` در دو پلتفرم بایت‌به‌بایت یکسان است) | هم‌سانی دو پلتفرم |
| `Android/test/security_announcement_and_routing_test.dart`، `Windows/test/...` | لمس بعد از بستن بنر روی متن عنوان انجام می‌شود، نه مرکز بنر | مرکز بنر با بزرگ‌شدن دکمه‌ها روی دکمهٔ اقدام می‌افتد؛ این تغییر فقط محل لمس تست را عوض می‌کند |
| `Android/test/responsive_promo_layout_test.dart` (جدید)، `Windows/...` | ۹ اندازه × ۲ مقیاس متن؛ بررسی سرریز و هدف لمسی ۴۴px | تست واکنش‌گرایی |
| `Android/test/RESPONSIVE_TESTS.md`، `Windows/test/RESPONSIVE_TESTS.md` (جدید) | دستور اجرای تست | درخواست پرامپت |

**تغییر برگشت‌داده‌شده:** محدودکردن متن با `maxLines` و `TextOverflow.ellipsis` (در `a25de21`). قرارداد تست `android_contract_and_widgets_test.dart` (حدود خط ۲۲۰۹) استفاده از `TextOverflow` و `overflow:` را در `lib/ui` ممنوع کرده است. در کامیت `cc8bd2b` این دو حذف شدند و قرارداد دیگر شکست نمی‌خورد.

رنگ‌ها، برند، متن‌ها، منطق API، state، پایگاه‌داده، احراز هویت و منطق سرور تغییر نکرده‌اند. هیچ breakpoint جدیدی اضافه نشده است؛ فقط `LayoutBuilder` محلی داخل بنر و آستانهٔ عرض ۳۰۰px (مقدار ثابت محلی) استفاده شده است.

## ۵. نتیجه تست
### وضعیت CI تا این لحظه
| کامیت | اجرا | نتیجه |
|---|---|---|
| `a25de21` | اندروید `49246845733` | شکست: تست ۴۴px با ارتفاع ۴۰px (`VisualDensity.compact`) |
| `0d09364` | اندروید `49247393053` | شکست: قرارداد `TextOverflow` (خط ۲۲۱۸) و تست ۲۵۹۴ |
| `cc8bd2b` | اندروید `49247995978` | شکست: سرریز عمودی `RenderFlex` در تست واکنش‌گرایی (۳۲۰ تا ۴۳۰px با متن ۲۰۰٪؛ تا ۳۶۲۶px) و تست ۲۵۹۴. قرارداد `TextOverflow` دیگر شکست نمی‌خورد. |
| `0d09364` | ویندوز پیش‌نویس `49247393052` | شکست: قرارداد `TextOverflow` در `Windows/test/sound_feedback_test.dart`؛ همان علت اندروید. ربات و analyze پاس شد. |

### تشخیص
- **سرریز ۳۲۰–۴۳۰px:** علت، `Row` با `Expanded` متن در عرض کم است. با حذف `ellipsis`، متن به‌جای برش، بلند می‌شود. اصلاح با چیدمان زیرِ ۳۰۰px انجام شد. **هنوز در CI تأیید نشده است.**
- **تست ۲۵۹۴:** بعد از بستن بنر، لمس مرکز بنر به `onOpen` نرسید. فرضیه: مرکز روی دکمهٔ اقدام افتاده است. این فرضیه از لاگ CI تأیید نشده؛ اصلاح تست با لمس متن عنوان انجام شد. **هنوز در CI تأیید نشده است.**

### نتیجه محلی
| پلتفرم | وضعیت | جزئیات |
|---|---|---|
| اندروید | غیرقابل‌تست محلی | Flutter نصب نیست؛ فقط در CI اجرا می‌شود |
| ویندوز | غیرقابل‌تست محلی | همین |
| ربات PHP | پاس (محلی، PHP 8.5 WASM) | ۵۳ فایل تست و لینت ۹۵ فایل بدون خطا (ربات تغییر نکرده است) |

## ۶. دستورات
- اندروید: `cd Android && flutter pub get && flutter test test/responsive_promo_layout_test.dart`
- ویندوز: `cd Windows && flutter pub get && flutter test test/responsive_promo_layout_test.dart`
- تحلیل: `flutter analyze --no-fatal-infos`
- ربات: `for t in Telegram-BOT/Tests/*-Test.php; do php "$t"; done`

## ۷. حدود و کارهای باقی‌مانده
- صفحه‌های اصلی (اتصال، تنظیمات، دستگاه، ورود) فقط به‌صورت استاتیک بررسی شدند و تست سرریز آن‌ها هنوز اضافه نشده است. فایل‌های تست با `NativeBridge` و کنترلرهای ساختگی موجود در `android_contract_and_widgets_test.dart` قابل گسترش هستند.
- بررسی بصری روی دستگاه یا مرورگر انجام نشده است.
