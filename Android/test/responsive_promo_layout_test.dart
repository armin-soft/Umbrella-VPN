import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/theme.dart';
import 'package:umbrella_vpn/models/models.dart';
import 'package:umbrella_vpn/ui/widgets/telegram_channel_dialog.dart';

/// اندازه های واقعی: موبایل کوچک، موبایل، تبلت، دسکتاپ و حالت افقی موبایل.
const List<Size> _sizes = <Size>[
  Size(320, 640),
  Size(360, 740),
  Size(375, 667),
  Size(430, 932),
  Size(768, 1024),
  Size(1024, 768),
  Size(1280, 800),
  Size(1440, 900),
  Size(1920, 1080),
  Size(640, 360),
];

/// ۱۰۰٪ معمولی و ۲۰۰٪ برای بزرگ نمایی مرورگر و فونت بزرگ سیستم (WCAG 2.2 - 1.4.4).
const List<double> _textScales = <double>[1.0, 2.0];

const PromoAnnouncement _longPromo = PromoAnnouncement(
  enabled: true,
  version: 3,
  title:
      'فروش ویژه تابستانه آمبرلا با پهنای باند نامحدود و پشتیبانی شبانه روزی برای همه کاربران',
  body:
      'اشتراک های پرسرعت با تخفیف استثنایی همین حالا در دسترس است. مهلت این پیشنهاد محدود است و تا پایان هفته ادامه دارد.',
  buttonText: 'فعال سازی اشتراک ویژه همین حالا',
  buttonUrl: 'https://t.me/UmbrellaSupport',
  intervalHours: 24,
);

Widget _host(Widget child, double textScale) {
  return MaterialApp(
    theme: AppTheme.dark(),
    builder: (BuildContext context, Widget? widget) {
      return MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: widget!,
      );
    },
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final Size size in _sizes) {
    for (final double scale in _textScales) {
      final String label =
          '${size.width.toInt()}×${size.height.toInt()} با متن ${(scale * 100).toInt()}٪';

      testWidgets('نوار اعلان در $label بدون سرریز و با هدف لمسی ۴۴ است',
          (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _host(
            // صفحهٔ اتصال بنر را داخل SingleChildScrollView نشان می دهد؛
            // بلندشدن در متن بزرگ با اسکرول جواب داده می شود و برش نمی شود.
            SingleChildScrollView(
              child: PromoBannerBar(
                promo: _longPromo,
                dense: size.width < 600,
                onOpen: () {},
                onAction: () {},
                onDismiss: () {},
              ),
            ),
            scale,
          ),
        );
        await tester.pump();

        // هر سرریز یا همپوشانی در Flutter خطای تست می شود.
        expect(tester.takeException(), isNull);

        final Size close =
            tester.getSize(find.byKey(const Key('promo_banner_dismiss_button')));
        expect(close.width, greaterThanOrEqualTo(44));
        expect(close.height, greaterThanOrEqualTo(44));

        final Size action =
            tester.getSize(find.byKey(const Key('promo_banner_action_button')));
        expect(action.height, greaterThanOrEqualTo(44));
      });

      testWidgets('گفت و گوی اعلان در $label بدون سرریز است',
          (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _host(
            PromoAnnouncementDialog(promo: _longPromo, animate: false),
            scale,
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
      });
    }
  }
}
