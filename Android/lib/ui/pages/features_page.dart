library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/theme.dart';
import '../../features/benchmark.dart';
import '../../features/experience.dart';
import '../../features/family.dart';
import '../../features/feature_controller.dart';
import '../../features/feature_settings.dart';
import '../../features/security_center.dart';
import '../../platform/native.dart';
import '../../state/toast_controller.dart';
import '../../vpn/vpn_controller.dart';
import '../widgets/common.dart';

class FeaturesPage extends StatelessWidget {
  const FeaturesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final FeatureController features = context.watch<FeatureController>();
    final VpnController vpn = context.watch<VpnController>();
    final FeatureSettings s = features.settings;
    void update(FeatureSettings next) => unawaited(features.update(next));

    return Scaffold(
      appBar: AppBar(title: const Text('امکانات پیشرفته')),
      body: ListView(
        padding: AppMetrics.responsivePagePadding(context),
        children: <Widget>[
          _SpeedSection(vpn: vpn),
          _section(context, 'اتصال هوشمند', Icons.auto_awesome_rounded, <Widget>[
            _switch(
              'انتخاب بر اساس سرعت دانلود واقعی',
              'سرور خودکار با سرعت دانلود سنجیده شده انتخاب می شود، نه فقط پینگ.',
              s.speedAwareSelection,
              (bool v) => update(s.copyWith(speedAwareSelection: v)),
            ),
            _switch(
              'اتصال دوگانه (دو مسیر پروتکلی)',
              'دو مسیر به همان سرور هم زمان آماده اند و با قطع یکی، بدون قطع تونل روی دیگری می رویم. نیازمند دست کم دو ورودی برای یک میزبان در اشتراک است.',
              s.dualConnection,
              (bool v) => update(s.copyWith(dualConnection: v)),
            ),
            const SizedBox(height: AppMetrics.space2),
            Wrap(
              spacing: AppMetrics.space2,
              children: <Widget>[
                for (final ConnectionMode mode in ConnectionMode.values)
                  ChoiceChip(
                    label: Text(mode.label),
                    selected: s.mode == mode,
                    onSelected: (_) => update(s.copyWith(mode: mode)),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.space2),
              child: Text(ModePreset.of(s.mode).description),
            ),
            _switch(
              'تشخیص فیلترینگ اپراتور',
              'مسمومیت DNS، قطع TLS و بستن پورت/UDP شناسایی و مسیر جایگزین (پروتکل و پورت) پیشنهاد می شود.',
              s.ispFilterGuard,
              (bool v) => update(s.copyWith(ispFilterGuard: v)),
            ),
            _dropdown<ObfuscationLevel>(
              'پنهان سازی ترافیک (شبیه HTTPS)',
              s.obfuscation,
              ObfuscationLevel.values,
              (ObfuscationLevel v) => v.label,
              (ObfuscationLevel v) => update(s.copyWith(obfuscation: v)),
            ),
          ]),
          _section(context, 'امنیت اتصال', Icons.shield_rounded, <Widget>[
            _switch(
              'کیل سوییچ (قطع ترافیک هنگام افت تونل)',
              features.alwaysOnVpn
                  ? 'فعال است و VPN همیشه روشن سیستم هم روشن است؛ ترافیک بیرون از تونل نمی رود.'
                  : 'مسیریابی سخت گیرانه فعال می شود. برای تضمین کامل، در تنظیمات VPN اندروید «همیشه روشن» و «مسدود کردن اتصال بدون VPN» را هم فعال کنید.',
              s.killSwitch,
              (bool v) => update(s.copyWith(killSwitch: v)),
            ),
            if (s.killSwitch && !features.alwaysOnVpn)
              OutlinedButton.icon(
                onPressed: () =>
                    unawaited(context.read<NativeBridge>().openVpnSystemSettings()),
                icon: const Icon(Icons.settings_rounded),
                label: const Text('باز کردن تنظیمات VPN اندروید (همیشه روشن / قفل)'),
              ),
            _switch(
              'محافظت از نشتی DNS و IPv6 و WebRTC',
              'DNS داخل تونل پاسخ داده می شود، IPv6 بیرون رونده بسته می شود و STUN/WebRTC از پروکسی می گذرد.',
              s.leakProtection,
              (bool v) => update(s.copyWith(leakProtection: v)),
            ),
            _switch(
              'مسدودسازی ردیاب ها در DNS',
              'دامنه های ردیابی و تبلیغات در سطح DNS رد می شوند.',
              s.dnsTrackerBlocking,
              (bool v) => update(s.copyWith(dnsTrackerBlocking: v)),
            ),
            _switch(
              'مسدودسازی بدافزار در DNS',
              'دامنه های مخرب و استخراج رمزارز در سطح DNS رد می شوند.',
              s.dnsMalwareBlocking,
              (bool v) => update(s.copyWith(dnsMalwareBlocking: v)),
            ),
            _dropdown<DnsTransport>(
              'انتقال DNS رمزنگاری شده',
              s.dnsTransport,
              DnsTransport.values,
              (DnsTransport v) => v.label,
              (DnsTransport v) => update(s.copyWith(dnsTransport: v)),
            ),
            _switch(
              'IPv6 داخل تونل',
              'اگر خاموش باشد، IPv6 بسته می شود تا نشتی نداشته باشد.',
              s.ipv6Enabled,
              (bool v) => update(s.copyWith(ipv6Enabled: v)),
            ),
            _switch(
              'قفل برنامه با اثر انگشت',
              features.biometricStatus == 'available'
                  ? 'با اثر انگشت یا رمز دستگاه باز می شود.'
                  : 'اثر انگشت تنظیم نشده است؛ رمز دستگاه استفاده می شود.',
              s.appLock,
              (bool v) => update(s.copyWith(appLock: v)),
            ),
            if (s.appLock)
              _dropdown<int>(
                'قفل خودکار پس از',
                s.appLockTimeoutMinutes,
                const <int>[0, 1, 5, 15, 30],
                (int v) => v == 0 ? 'هر بار خروج از برنامه' : '$v دقیقه',
                (int v) => update(s.copyWith(appLockTimeoutMinutes: v)),
              ),
            ListTile(
              leading: const Icon(Icons.key_rounded),
              title: const Text('رمزنگاری تنظیمات با Keystore'),
              subtitle: Text(features.vaultAvailable
                  ? 'فعال است؛ کلید AES-256 داخل Keystore اندروید می ماند.'
                  : 'روی این دستگاه در دسترس نیست؛ تنظیمات بدون رمزنگاری ذخیره می شود.'),
            ),
          ]),
          _section(context, 'وای فای و شبکه', Icons.wifi_rounded, <Widget>[
            _switch(
              'اتصال خودکار در وای فای ناشناس',
              'وقتی به وای فای ناشناخته وصل شوید، آمبرلا خودش وصل می شود.',
              s.autoConnectUnknownWifi,
              (bool v) => update(s.copyWith(autoConnectUnknownWifi: v)),
            ),
            _switch(
              'محافظت از وای فای جعلی و ربودن DNS',
              'تغییر هم زمان سخت افزار، دروازه یا DNS شبکه هم نام هشدار داده می شود.',
              s.evilTwinGuard,
              (bool v) => update(s.copyWith(evilTwinGuard: v)),
            ),
            ListTile(
              leading: const Icon(Icons.router_rounded),
              title: Text(features.lastWifi?.ssid.isNotEmpty == true
                  ? 'شبکه فعلی: ${features.lastWifi!.ssid}'
                  : 'شبکه وای فای فعلی خوانده نشد'),
              subtitle: Text(
                features.lastEvilTwin?.reasons.join(' ') ??
                    'برای خواندن نام شبکه ممکن است مجوز مکان لازم باشد.',
              ),
              trailing: OutlinedButton(
                onPressed: () => unawaited(features.trustCurrentWifi()),
                child: const Text('این شبکه امن است'),
              ),
            ),
            if (s.knownWifiSsids.isNotEmpty)
              Wrap(
                spacing: AppMetrics.space2,
                children: <Widget>[
                  for (final String ssid in s.knownWifiSsids)
                    Chip(
                      label: Text(ssid),
                      onDeleted: () => update(s.copyWith(
                        knownWifiSsids: s.knownWifiSsids
                            .where((String x) => x != ssid)
                            .toList(),
                      )),
                    ),
                ],
              ),
          ]),
          _ListsSection(features: features),
          _FamilySection(features: features),
          _section(context, 'ظاهر و تجربه', Icons.palette_rounded, <Widget>[
            _switch(
              'تم فصلی',
              'رنگ برنامه با فصل عوض می شود: ${SeasonalTheme.forDate(DateTime.now()).label} فعلی.',
              s.seasonalTheme,
              (bool v) => update(s.copyWith(seasonalTheme: v)),
            ),
            Wrap(
              spacing: AppMetrics.space2,
              children: <Widget>[
                ChoiceChip(
                  label: const Text('خودکار'),
                  selected: s.accentName.isEmpty,
                  onSelected: (_) => update(s.copyWith(accentName: '')),
                ),
                for (final MapEntry<String, Color> accent
                    in accentChoices.entries)
                  ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: accent.value),
                    label: Text(accent.key),
                    selected: s.accentName == accent.key,
                    onSelected: (_) =>
                        update(s.copyWith(accentName: accent.key)),
                  ),
              ],
            ),
            _slider(
              'اندازه قلم',
              s.fontScale,
              0.85,
              1.4,
              (double v) => update(s.copyWith(fontScale: v)),
            ),
            _slider(
              'گردی گوشه ها',
              s.cornerRadiusScale,
              0.5,
              1.8,
              (double v) => update(s.copyWith(cornerRadiusScale: v)),
            ),
            ListTile(
              leading: const Icon(Icons.school_rounded),
              title: const Text('آموزش تعاملی'),
              subtitle: const Text('راهنمای گام به گام امکانات برنامه'),
              trailing: OutlinedButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  features.tutorial.start();
                },
                child: const Text('شروع'),
              ),
            ),
            _switch(
              'فرمان صوتی',
              'بگویید: «وصل کن»، «قطع کن»، «حالت بازی»، «تست سرعت».',
              s.voiceCommands,
              (bool v) => update(s.copyWith(voiceCommands: v)),
            ),
            if (s.voiceCommands)
              FilledButton.icon(
                onPressed: () async {
                  final VoiceAction action = await features.runVoiceCommand();
                  if (context.mounted) {
                    context.read<ToastController>().warning(
                          'فرمان صوتی',
                          VoiceCommandParser.labelFor(action),
                        );
                  }
                },
                icon: const Icon(Icons.mic_rounded),
                label: const Text('گفتن فرمان'),
              ),
            const ListTile(
              leading: Icon(Icons.widgets_rounded),
              title: Text('ویجت و میانبر سریع'),
              subtitle: Text(
                  'ویجت «اتصال سریع آمبرلا» را به صفحه اصلی اضافه کنید؛ میانبرهای نگه داشتن آیکون برنامه هم فعال اند.'),
            ),
          ]),
          _LinkScanSection(features: features),
          _ReportsSection(features: features),
          const SizedBox(height: AppMetrics.space6),
        ],
      ),
    );
  }

  static Widget _section(
    BuildContext context,
    String title,
    IconData icon,
    List<Widget> children,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.space4),
      child: GlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, color: context.colors.primary),
                const SizedBox(width: AppMetrics.space2),
                Text(title, style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: AppMetrics.space2),
            ...children,
          ],
        ),
      ),
    );
  }

  static Widget _switch(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      onChanged: onChanged,
    );
  }

  static Widget _dropdown<T>(
    String title,
    T value,
    List<T> values,
    String Function(T) label,
    ValueChanged<T> onChanged,
  ) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      trailing: DropdownButton<T>(
        value: values.contains(value) ? value : values.first,
        items: <DropdownMenuItem<T>>[
          for (final T v in values)
            DropdownMenuItem<T>(value: v, child: Text(label(v))),
        ],
        onChanged: (T? v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }

  static Widget _slider(
    String title,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('$title: ${value.toStringAsFixed(2)}'),
        Slider(value: value, min: min, max: max, onChanged: onChanged),
      ],
    );
  }
}

class _SpeedSection extends StatelessWidget {
  const _SpeedSection({required this.vpn});

  final VpnController vpn;

  @override
  Widget build(BuildContext context) {
    final List<NodeBenchmark> benchmarks = BenchmarkRegistry.instance.all;
    return FeaturesPage._section(
      context,
      'سنجش سرعت و بنچمارک سرورها',
      Icons.speed_rounded,
      <Widget>[
        if (vpn.speedSamplesMbps.isNotEmpty)
          SizedBox(
            height: 140,
            child: CustomPaint(
              painter: _SpeedChartPainter(
                samples: vpn.speedSamplesMbps,
                color: context.colors.primary,
                gridColor: context.colors.border,
              ),
              size: Size.infinite,
            ),
          ),
        if (vpn.speedResult != null)
          Text(
            'دانلود ${vpn.speedResult!.download.megabitsPerSecond.toStringAsFixed(1)} '
            'مگابیت بر ثانیه — آپلود ${vpn.speedResult!.upload.megabitsPerSecond.toStringAsFixed(1)} مگابیت بر ثانیه',
          ),
        if (vpn.speedError.isNotEmpty) Text(vpn.speedError),
        const SizedBox(height: AppMetrics.space2),
        FilledButton.icon(
          onPressed: vpn.isConnected && !vpn.speedTesting
              ? () => unawaited(vpn.measureSpeed())
              : null,
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(vpn.speedTesting
              ? 'در حال سنجش ${vpn.speedPhase == 'upload' ? 'آپلود' : 'دانلود'}…'
              : vpn.isConnected
                  ? 'شروع سنجش سرعت'
                  : 'برای سنجش سرعت ابتدا وصل شوید'),
        ),
        if (benchmarks.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppMetrics.space3),
          const Text('بنچمارک هر ورودی (دانلود/آپلود/پینگ/جیتر/اتلاف):'),
          for (final NodeBenchmark b in benchmarks.take(10))
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(b.nodeId),
              subtitle: Text(
                '↓ ${b.downloadMbps.toStringAsFixed(1)}  '
                '↑ ${b.uploadMbps.toStringAsFixed(1)} مگابیت — '
                'پینگ ${b.pingMs}ms — جیتر ${b.jitterMs}ms — '
                'اتلاف ${b.lossPercent.toStringAsFixed(0)}٪',
              ),
            ),
        ],
      ],
    );
  }
}

class _SpeedChartPainter extends CustomPainter {
  const _SpeedChartPainter({
    required this.samples,
    required this.color,
    required this.gridColor,
  });

  final List<double> samples;
  final Color color;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty) return;
    final double maxValue = math.max(1, samples.reduce(math.max)) * 1.15;
    final Paint grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (int i = 1; i <= 3; i++) {
      final double y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final Path path = Path();
    for (int i = 0; i < samples.length; i++) {
      final double x =
          samples.length == 1 ? size.width : size.width * i / (samples.length - 1);
      final double y = size.height - (samples[i] / maxValue) * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
    final Path fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()..color = color.withValues(alpha: 0.18),
    );
  }

  @override
  bool shouldRepaint(_SpeedChartPainter old) =>
      old.samples != samples || old.color != color;
}

class _ListsSection extends StatefulWidget {
  const _ListsSection({required this.features});

  final FeatureController features;

  @override
  State<_ListsSection> createState() => _ListsSectionState();
}

class _ListsSectionState extends State<_ListsSection> {
  final TextEditingController _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _addTo(String which) async {
    final String value = _input.text.trim();
    if (value.isEmpty) return;
    final FeatureSettings s = widget.features.settings;
    List<String> add(List<String> list) =>
        <String>{...list, value}.toList();
    final FeatureSettings next = switch (which) {
      'whiteSite' => s.copyWith(whitelistSites: add(s.whitelistSites)),
      'blackSite' => s.copyWith(blacklistSites: add(s.blacklistSites)),
      'whiteApp' => s.copyWith(whitelistApps: add(s.whitelistApps)),
      'blackApp' => s.copyWith(blacklistApps: add(s.blacklistApps)),
      'splitProxy' => s.copyWith(splitRules: <SplitRule>[
          ...s.splitRules,
          SplitRule(kind: _kindOf(value), value: value, action: SplitAction.proxy),
        ]),
      'splitDirect' => s.copyWith(splitRules: <SplitRule>[
          ...s.splitRules,
          SplitRule(kind: _kindOf(value), value: value, action: SplitAction.direct),
        ]),
      _ => s.copyWith(splitRules: <SplitRule>[
          ...s.splitRules,
          SplitRule(kind: _kindOf(value), value: value, action: SplitAction.block),
        ]),
    };
    _input.clear();
    await widget.features.update(next);
  }

  String _kindOf(String value) {
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}').hasMatch(value) ||
        value.contains(':')) {
      return 'ip';
    }
    if (!value.contains('.') ||
        RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$').hasMatch(value) &&
            value.split('.').length >= 3 &&
            !value.endsWith('.ir') &&
            !value.endsWith('.com')) {
      return 'app';
    }
    return 'site';
  }

  @override
  Widget build(BuildContext context) {
    final FeatureSettings s = widget.features.settings;
    Widget chips(List<String> values, ValueChanged<List<String>> onRemove) {
      if (values.isEmpty) return const SizedBox.shrink();
      return Wrap(
        spacing: AppMetrics.space2,
        children: <Widget>[
          for (final String v in values)
            Chip(
              label: Text(v),
              onDeleted: () =>
                  onRemove(values.where((String x) => x != v).toList()),
            ),
        ],
      );
    }

    return FeaturesPage._section(
      context,
      'فهرست شخصی و تقسیم تونل دقیق',
      Icons.alt_route_rounded,
      <Widget>[
        const Text(
            'سایت (example.com)، برنامه (نام بسته) یا آی پی/CIDR وارد کنید؛ نوع آن خودکار تشخیص داده می شود.'),
        TextField(
          controller: _input,
          decoration: const InputDecoration(
            hintText: 'example.com یا com.example.app یا 1.2.3.0/24',
          ),
        ),
        Wrap(
          spacing: AppMetrics.space2,
          children: <Widget>[
            OutlinedButton(
              onPressed: () => unawaited(_addTo('whiteSite')),
              child: const Text('سایت مجاز'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_addTo('blackSite')),
              child: const Text('سایت مسدود'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_addTo('whiteApp')),
              child: const Text('برنامه مجاز'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_addTo('blackApp')),
              child: const Text('برنامه مسدود'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_addTo('splitProxy')),
              child: const Text('از تونل'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_addTo('splitDirect')),
              child: const Text('مستقیم'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_addTo('splitBlock')),
              child: const Text('مسدود'),
            ),
          ],
        ),
        chips(s.whitelistSites,
            (List<String> v) => unawaited(widget.features.update(s.copyWith(whitelistSites: v)))),
        chips(s.blacklistSites,
            (List<String> v) => unawaited(widget.features.update(s.copyWith(blacklistSites: v)))),
        chips(s.whitelistApps,
            (List<String> v) => unawaited(widget.features.update(s.copyWith(whitelistApps: v)))),
        chips(s.blacklistApps,
            (List<String> v) => unawaited(widget.features.update(s.copyWith(blacklistApps: v)))),
        for (final SplitRule rule in s.splitRules)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text('${rule.value} (${rule.kind})'),
            subtitle: Text(switch (rule.action) {
              SplitAction.proxy => 'از تونل',
              SplitAction.direct => 'مستقیم',
              SplitAction.block => 'مسدود',
            }),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () => unawaited(widget.features.update(
                s.copyWith(
                  splitRules:
                      s.splitRules.where((SplitRule r) => r != rule).toList(),
                ),
              )),
            ),
          ),
      ],
    );
  }
}

class _FamilySection extends StatelessWidget {
  const _FamilySection({required this.features});

  final FeatureController features;

  @override
  Widget build(BuildContext context) {
    final FeatureSettings s = features.settings;
    return FeaturesPage._section(
      context,
      'خانواده و کودک',
      Icons.family_restroom_rounded,
      <Widget>[
        for (final FamilyProfile profile in features.profiles)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(profile.role == MemberRole.child
                ? Icons.child_care_rounded
                : Icons.person_rounded),
            title: Text(profile.name),
            subtitle: Text(
              'دسته های مسدود: ${profile.blockedCategories.map((ContentCategory c) => c.label).join('، ')}'
              '${profile.dailyTotalLimitMinutes > 0 ? ' — سقف روزانه ${profile.dailyTotalLimitMinutes} دقیقه' : ''}',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Switch(
                  value: s.activeProfileId == profile.id,
                  onChanged: (bool v) => unawaited(features.update(
                    s.copyWith(activeProfileId: v ? profile.id : ''),
                  )),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () =>
                      unawaited(features.deleteProfile(profile.id)),
                ),
              ],
            ),
            onTap: () => unawaited(_editProfile(context, profile)),
          ),
        OutlinedButton.icon(
          onPressed: () => unawaited(_editProfile(
            context,
            FamilyProfile(
              id: 'p${DateTime.now().millisecondsSinceEpoch}',
              name: '',
            ),
          )),
          icon: const Icon(Icons.add_rounded),
          label: const Text('پروفایل جدید'),
        ),
        FeaturesPage._switch(
          'حالت مدرسه / کار (فقط مجازها)',
          'فقط سایت ها و برنامه های مجاز پروفایل فعال باز می شوند؛ بقیه مسدود است.',
          s.schoolWorkMode,
          (bool v) => unawaited(features.update(s.copyWith(schoolWorkMode: v))),
        ),
        if (features.activeProfile != null)
          OutlinedButton.icon(
            onPressed: () {
              final WeeklyChildReport? report =
                  features.weeklyChildReport(features.activeProfile!.id);
              _showText(context, 'گزارش هفتگی کودک',
                  report?.toPersianText() ?? 'داده ای ثبت نشده است.');
            },
            icon: const Icon(Icons.summarize_rounded),
            label: const Text('گزارش هفتگی کودک'),
          ),
      ],
    );
  }

  Future<void> _editProfile(
      BuildContext context, FamilyProfile profile) async {
    final TextEditingController name =
        TextEditingController(text: profile.name);
    final TextEditingController limit = TextEditingController(
      text: profile.dailyTotalLimitMinutes > 0
          ? '${profile.dailyTotalLimitMinutes}'
          : '',
    );
    final TextEditingController appLimit = TextEditingController(
      text: profile.dailyAppLimitsMinutes.entries
          .map((MapEntry<String, int> e) => '${e.key}=${e.value}')
          .join(', '),
    );
    final TextEditingController allowedSites =
        TextEditingController(text: profile.schoolWorkAllowedSites.join(', '));
    final Set<ContentCategory> blocked =
        Set<ContentCategory>.of(profile.blockedCategories);
    final bool? saved = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) => AlertDialog(
          scrollable: true,
          title: const Text('پروفایل عضو خانواده'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'نام'),
                ),
                const SizedBox(height: AppMetrics.space3),
                const Text('دسته های مسدود:'),
                Wrap(
                  spacing: AppMetrics.space2,
                  children: <Widget>[
                    for (final ContentCategory category
                        in ContentCategory.values)
                      FilterChip(
                        label: Text(category.label),
                        selected: blocked.contains(category),
                        onSelected: (bool v) => setState(() {
                          if (v) {
                            blocked.add(category);
                          } else {
                            blocked.remove(category);
                          }
                        }),
                      ),
                  ],
                ),
                TextField(
                  controller: limit,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'سقف استفاده روزانه (دقیقه، خالی = بدون سقف)',
                  ),
                ),
                TextField(
                  controller: appLimit,
                  decoration: const InputDecoration(
                    labelText: 'سقف هر برنامه: com.example.app=60, …',
                  ),
                ),
                TextField(
                  controller: allowedSites,
                  decoration: const InputDecoration(
                    labelText: 'سایت های مجاز مدرسه/کار (با کاما)',
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final Map<String, int> appLimits = <String, int>{};
    for (final String part in appLimit.text.split(',')) {
      final List<String> kv = part.split('=');
      if (kv.length == 2) {
        final int? minutes = int.tryParse(kv[1].trim());
        if (minutes != null && minutes > 0) {
          appLimits[kv[0].trim()] = minutes;
        }
      }
    }
    await features.saveProfile(profile.copyWith(
      name: name.text.trim().isEmpty ? 'بدون نام' : name.text.trim(),
      blockedCategories: blocked,
      dailyTotalLimitMinutes: int.tryParse(limit.text.trim()) ?? 0,
      dailyAppLimitsMinutes: appLimits,
      schoolWorkAllowedSites: allowedSites.text
          .split(',')
          .map((String v) => v.trim())
          .where((String v) => v.isNotEmpty)
          .toList(),
    ));
  }
}

class _LinkScanSection extends StatefulWidget {
  const _LinkScanSection({required this.features});

  final FeatureController features;

  @override
  State<_LinkScanSection> createState() => _LinkScanSectionState();
}

class _LinkScanSectionState extends State<_LinkScanSection> {
  final TextEditingController _url = TextEditingController();
  LinkScanResult? _result;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final FeatureSettings s = widget.features.settings;
    return FeaturesPage._section(
      context,
      'اسکن پیوند و دانلود',
      Icons.link_rounded,
      <Widget>[
        FeaturesPage._switch(
          'اسکن پیوند قبل از باز کردن',
          'پیوندهای مخرب و فایل های اجرایی مشکوک قبل از باز شدن بررسی می شوند.',
          s.linkScan,
          (bool v) =>
              unawaited(widget.features.update(s.copyWith(linkScan: v))),
        ),
        FeaturesPage._switch(
          'هشدار فیشینگ بانکی',
          'درگاه های بانکی جعلی با دامنه غیررسمی هشدار داده می شوند.',
          s.bankPhishingGuard,
          (bool v) => unawaited(
              widget.features.update(s.copyWith(bankPhishingGuard: v))),
        ),
        TextField(
          controller: _url,
          decoration: const InputDecoration(hintText: 'https://…'),
        ),
        OutlinedButton.icon(
          onPressed: () => setState(() {
            _result = widget.features.scanLink(_url.text.trim());
          }),
          icon: const Icon(Icons.search_rounded),
          label: const Text('اسکن کن'),
        ),
        if (_result != null)
          Text(
            switch (_result!.verdict) {
              LinkScanVerdict.safe => 'امن به نظر می رسد.',
              LinkScanVerdict.suspicious =>
                'مشکوک: ${_result!.reasons.join(' ')}',
              LinkScanVerdict.dangerous =>
                'خطرناک و مسدود: ${_result!.reasons.join(' ')}',
            },
          ),
      ],
    );
  }
}

class _ReportsSection extends StatelessWidget {
  const _ReportsSection({required this.features});

  final FeatureController features;

  @override
  Widget build(BuildContext context) {
    final FeatureSettings s = features.settings;
    return FeaturesPage._section(
      context,
      'گزارش ها و شفافیت',
      Icons.description_rounded,
      <Widget>[
        FeaturesPage._switch(
          'گزارش امنیتی هفتگی',
          'خلاصه رویدادهای امنیتی و امتیاز حفاظت هر هفته ساخته می شود.',
          s.weeklySecurityReport,
          (bool v) => unawaited(
              features.update(s.copyWith(weeklySecurityReport: v))),
        ),
        OutlinedButton.icon(
          onPressed: () => _showText(
            context,
            'گزارش امنیتی هفتگی',
            features.weeklyReport().toPersianText(),
          ),
          icon: const Icon(Icons.security_rounded),
          label: const Text('مشاهده گزارش امنیتی هفتگی'),
        ),
        OutlinedButton.icon(
          onPressed: () => _showText(
            context,
            'گزارش شفافیت',
            TransparencyReport(
              appVersion: AppConfig.versionLabel,
              gatewayHost:
                  Uri.tryParse(AppConfig.gatewayBase)?.host ?? '—',
              generatedAt: DateTime.now(),
            ).toPersianText(),
          ),
          icon: const Icon(Icons.visibility_rounded),
          label: const Text('گزارش شفافیت (چه داده ای جمع می شود)'),
        ),
      ],
    );
  }
}

void _showText(BuildContext context, String title, String body) {
  unawaited(showDialog<void>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: SingleChildScrollView(child: SelectableText(body)),
      actions: <Widget>[
        TextButton(
          onPressed: () =>
              unawaited(Clipboard.setData(ClipboardData(text: body))),
          child: const Text('کپی'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('بستن'),
        ),
      ],
    ),
  ));
}
