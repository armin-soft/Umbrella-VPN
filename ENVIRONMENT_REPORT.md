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
| `Android/lib/ui/widgets/telegram_channel_dialog.dart` | عنوان: حداکثر ۲ خط با ellipsis؛ توضیح: حداکثر ۲ (فشرده) یا ۳ خط؛ دکمهٔ بستن از ۳۶ به ۴۴px؛ دکمهٔ اقدام به ارتفاع ۴۴px | جلوگیری از بلندشدن نامحدود نوار در متن بزرگ؛ اهداف لمسی ۴۴px |
| `Windows/lib/ui/widgets/telegram_channel_dialog.dart` | همین تغییر | هم‌سانی دو پلتفرم |
| `Android/test/responsive_promo_layout_test.dart` (جدید) | تست در ۹ اندازه × ۲ مقیاس متن برای نوار و گفت‌وگوی اعلان | بررسی سرریز و هدف لمسی |
| `Windows/test/responsive_promo_layout_test.dart` (جدید) | همین تست | هم‌سانی |
| `Android/test/RESPONSIVE_TESTS.md`، `Windows/test/RESPONSIVE_TESTS.md` | دستور اجرای تست | درخواست پرامپت |

رنگ‌ها، برند، منطق API، state و مسیرهای سرور تغییر نکرده‌اند. مقیاس کلی فونت و breakpointها دست‌نخورده‌اند.

## ۵. نتیجه تست
| پلتفرم | وضعیت | جزئیات |
|---|---|---|
| اندروید | غیرقابل‌تست در این محیط | در CI با `flutter test` اجرا می‌شود (کامیت بعد از این گزارش). |
| ویندوز | غیرقابل‌تست در این محیط | در CI با `flutter test` اجرا می‌شود. |
| ربات PHP | پاس (محلی، PHP 8.5 WASM) | ۵۳ فایل تست و لینت ۹۵ فایل بدون خطا. |

## ۶. دستورات
- اندروید: `cd Android && flutter pub get && flutter test test/responsive_promo_layout_test.dart`
- ویندوز: `cd Windows && flutter pub get && flutter test test/responsive_promo_layout_test.dart`
- تحلیل: `flutter analyze --no-fatal-infos`
- ربات: `for t in Telegram-BOT/Tests/*-Test.php; do php "$t"; done`

## ۷. حدود و کارهای باقی‌مانده
- صفحه‌های اصلی (اتصال، تنظیمات، دستگاه، ورود) فقط به‌صورت استاتیک بررسی شدند و تست سرریز آن‌ها هنوز اضافه نشده است. فایل‌های تست با `NativeBridge` و کنترلرهای ساختگی موجود در `android_contract_and_widgets_test.dart` قابل گسترش هستند.
- بررسی بصری روی دستگاه یا مرورگر انجام نشده است.
