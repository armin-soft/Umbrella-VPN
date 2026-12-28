# تست واکنش‌گرایی

فایل `responsive_promo_layout_test.dart` نوار اعلان و گفت‌وگوی اعلان را در اندازه‌های ۳۲۰ تا ۱۹۲۰ پیکسل و مقیاس متن ۱۰۰٪ و ۲۰۰٪ اجرا می‌کند.

فایل `responsive_layout_sweep_test.dart` کامپوننت‌های مشترک (PageHeader، SectionHeader، GradientButton، AnchoredSelectField، EmptyState، IconAction) را با متن طولانی فارسی در ۱۳ اندازه از ۳۲۰×۴۸۰ تا ۳۴۴۰×۱۴۴۰ (شامل ارتفاع کوتاه ۸۰۰×۳۶۰ و ultrawide) و مقیاس متن ۱۰۰٪ و ۲۰۰٪ اجرا می‌کند.

اجرا (از ریشهٔ همین پوشه پروژه):

    flutter pub get
    flutter test test/responsive_promo_layout_test.dart test/responsive_layout_sweep_test.dart

هر سرریز (RenderFlex overflow) خطای تست است. همچنین اندازهٔ دکمهٔ بستن نوار باید حداقل ۴۴px باشد.
