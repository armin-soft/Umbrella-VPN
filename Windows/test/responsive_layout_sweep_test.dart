import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:umbrella_vpn/core/theme.dart';
import 'package:umbrella_vpn/ui/widgets/common.dart';

// پیمایش اندازه‌های نماینده از باریک‌ترین حالت تا ultrawide و ارتفاع کوتاه،
// با مقیاس متن ۱۰۰٪ و ۲۰۰٪. هر سرریز RenderFlex خطای تست است.
const List<Size> _sizes = <Size>[
  Size(320, 480),
  Size(360, 740),
  Size(420, 800),
  Size(520, 800),
  Size(600, 960),
  Size(720, 900),
  Size(800, 360),
  Size(840, 1000),
  Size(1024, 768),
  Size(1280, 800),
  Size(1920, 1080),
  Size(2560, 1440),
  Size(3440, 1440),
];

Widget _host(double textScale) {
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
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppMetrics.space4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const PageHeader(
                  title: 'عنوان بسیار طولانی صفحه برای سنجش شکست متن در عرض کم',
                  subtitle:
                      'توضیح طولانی زیر عنوان که در مقیاس متن بزرگ هم باید کامل و خوانا بماند و از کانتینر بیرون نزند',
                  icon: Icons.shield_outlined,
                  actions: <Widget>[
                    IconAction(
                      key: Key('sweep_icon_action'),
                      icon: Icons.settings_outlined,
                      onTap: _noop,
                    ),
                  ],
                ),
                const SizedBox(height: AppMetrics.space4),
                SectionHeader(
                  title: 'عنوان بخش با متن طولانی و دکمه اقدام در کنار آن',
                  subtitle: 'زیرعنوان بخش',
                  icon: Icons.tune_outlined,
                  trailing: TextButton(
                    onPressed: () {},
                    child: const Text('مشاهده همه موارد و جزئیات بیشتر'),
                  ),
                ),
                const SizedBox(height: AppMetrics.space4),
                GradientButton(
                  label:
                      'فعال سازی اشتراک ویژه با پهنای باند نامحدود و پشتیبانی شبانه روزی',
                  icon: Icons.bolt_outlined,
                  onPressed: () {},
                ),
                const SizedBox(height: AppMetrics.space4),
                AnchoredSelectField<String>(
                  label: 'انتخاب سرور و مسیر اتصال پیش فرض برای همه شبکه ها',
                  value: 'auto',
                  options: const <SelectOption<String>>[
                    SelectOption<String>(
                      value: 'auto',
                      label: 'انتخاب خودکار بهترین سرور بر اساس سرعت و پایداری',
                    ),
                    SelectOption<String>(value: 'manual', label: 'دستی'),
                  ],
                  onChanged: (_) {},
                ),
                const SizedBox(height: AppMetrics.space4),
                const SizedBox(
                  height: 300,
                  child: EmptyState(
                    icon: Icons.inbox_outlined,
                    title: 'موردی برای نمایش وجود ندارد',
                    message:
                        'وقتی داده ای ثبت شود در همین بخش نمایش داده می شود و این متن طولانی نباید در ارتفاع محدود سرریز کند',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void _noop() {}

void main() {
  for (final Size size in _sizes) {
    for (final double scale in <double>[1.0, 2.0]) {
      testWidgets(
        'کامپوننت های مشترک در ${size.width.toInt()}×${size.height.toInt()} '
        'با متن ${(scale * 100).toInt()}٪ بدون سرریزند',
        (WidgetTester tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(_host(scale));
          await tester.pump();

          expect(tester.takeException(), isNull);

          final Size iconAction =
              tester.getSize(find.byKey(const Key('sweep_icon_action')));
          expect(iconAction.width, greaterThanOrEqualTo(44));
          expect(iconAction.height, greaterThanOrEqualTo(44));
        },
      );
    }
  }
}
