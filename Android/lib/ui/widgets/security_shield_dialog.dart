import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/persian.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/security_allowlist.dart';
import '../../state/security_controller.dart';
import '../../state/toast_controller.dart';
import 'common.dart';

class SecurityShieldLogo extends StatelessWidget {
  const SecurityShieldLogo({
    super.key,
    required this.danger,
    required this.size,
  });

  final bool danger;
  final double size;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return ClipOval(
      child: TickerMode(
        enabled: true,
        child: Image.asset(
          danger ? BrandAssets.securityAlert : BrandAssets.securityShield,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder:
              (BuildContext context, Object error, StackTrace? stack) =>
                  Container(
                    width: size,
                    height: size,
                    color: danger
                        ? colors.danger.withValues(alpha: 0.14)
                        : colors.success.withValues(alpha: 0.14),
                    child: Icon(
                      danger
                          ? Icons.gpp_bad_rounded
                          : Icons.verified_user_rounded,
                      size: size * 0.6,
                      color: danger ? colors.danger : colors.success,
                    ),
                  ),
        ),
      ),
    );
  }
}

class SecurityStatusBadge extends StatelessWidget {
  const SecurityStatusBadge({super.key, this.dense = false});

  final bool dense;

  @override
  Widget build(BuildContext context) {
    final SecurityScannerController? security = context
        .maybeWatch<SecurityScannerController>();
    if (security == null) {
      return const SizedBox.shrink();
    }
    final UmbrellaColors colors = context.colors;
    final bool danger = security.hasBlockingThreats;
    final bool scanning =
        security.scanning && !security.hasCompletedInitialScan;
    final Color fg = danger
        ? colors.danger
        : (scanning ? colors.primary : colors.success);
    final Color bg = danger
        ? colors.danger.withValues(alpha: 0.14)
        : (scanning
              ? colors.primarySoft
              : colors.success.withValues(alpha: 0.14));

    return Tooltip(
      message: danger
          ? 'تهدید یا فیلترشکن ناسازگار شناسایی شد؛ برای حذف ضربه بزنید'
          : 'سپر امنیتی آمبرلا همیشه فعال است؛ لینک های مخرب خودکار مسدود می شوند',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey<String>('security-status-badge'),
          borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
          onTap: () {
            playUiClick(context);
            unawaited(SecurityShieldDialog.show(context));
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppMetrics.minTouchTarget,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Ink(
                padding: EdgeInsets.symmetric(
                  horizontal: dense ? AppMetrics.space2 : AppMetrics.space3,
                  vertical: AppMetrics.space1,
                ),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
                  border: Border.all(color: fg.withValues(alpha: 0.42)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (scanning || security.remediating)
                      SizedBox(
                        width: AppMetrics.iconXs,
                        height: AppMetrics.iconXs,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: fg,
                        ),
                      )
                    else
                      SecurityShieldLogo(
                        danger: danger,
                        size: dense ? AppMetrics.iconSm : AppMetrics.iconMd,
                      ),
                    SizedBox(
                      width: dense ? AppMetrics.space1 : AppMetrics.space2,
                    ),
                    Flexible(
                      child: Text(
                        security.shortBadgeLabel,
                        softWrap: true,
                        style: TextStyle(
                          fontSize: dense
                              ? AppMetrics.fontCaption
                              : AppMetrics.fontSmall,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SecurityShieldDialog extends StatelessWidget {
  const SecurityShieldDialog({super.key});

  static bool _isOpen = false;

  static Future<void> show(BuildContext context) async {
    if (_isOpen) return;
    _isOpen = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => const SecurityShieldDialog(),
      );
    } finally {
      _isOpen = false;
    }
  }

  static Future<void> _showAllowlist(
    BuildContext context,
    SecurityAllowlist allowlist,
  ) {
    return showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        final UmbrellaColors colors = dialogContext.colors;
        return Dialog(
          backgroundColor: colors.surface,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.space4,
            vertical: AppMetrics.space5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
            side: BorderSide(color: colors.border),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: AppMetrics.dialogMaxWidth,
              maxHeight: math.min(
                AppMetrics.dialogMaxHeight,
                MediaQuery.sizeOf(dialogContext).height * 0.9,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppMetrics.space4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(
                    child: SingleChildScrollView(
                      child: _AllowlistSection(allowlist: allowlist),
                    ),
                  ),
                  const SizedBox(height: AppMetrics.space3),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: const Text('بستن'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final SecurityScannerController? security = context
        .maybeWatch<SecurityScannerController>();
    final ToastController? toasts = context.maybeRead<ToastController>();
    final UmbrellaColors colors = context.colors;
    final bool danger = security?.hasThreats ?? false;
    final SecurityScanResult report =
        security?.lastResult ?? const SecurityScanResult();
    final List<NeutralizedSecurityEvent> neutralized =
        security?.neutralizedEvents ?? const <NeutralizedSecurityEvent>[];

    return Dialog(
      backgroundColor: colors.surface,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.space4,
        vertical: AppMetrics.space5,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        side: BorderSide(
          color: danger ? colors.danger.withValues(alpha: 0.45) : colors.border,
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: AppMetrics.dialogMaxWidth,
          maxHeight: math.min(
            AppMetrics.dialogMaxHeight,
            MediaQuery.sizeOf(context).height * 0.9,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppMetrics.space4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  SecurityShieldLogo(
                    danger: danger,
                    size: AppMetrics.iconBoxLg,
                  ),
                  const SizedBox(width: AppMetrics.space3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'سپر امنیتی همیشه فعال آمبرلا',
                          style: TextStyle(
                            fontSize: AppMetrics.fontButton,
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppMetrics.space1),
                        Text(
                          danger
                              ? 'برای امنیت اتصال، اجرای هم زمان بدافزارها و فیلترشکن های ناسازگار مسدود است.'
                              : 'دستگاه در برابر بدافزارها، فایل های آلوده و فیلترشکن های ناسازگار ایمن است.',
                          style: TextStyle(
                            fontSize: AppMetrics.fontSmall,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'بستن',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.space2),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      const SizedBox(height: AppMetrics.space3),
                      Wrap(
                        spacing: AppMetrics.space2,
                        runSpacing: AppMetrics.space2,
                        children: <Widget>[
                          _StatChip(
                            icon: Icons.apps_rounded,
                            label:
                                'برنامه های بررسی شده: ${Fa.num(report.scannedApps)}',
                          ),
                          _StatChip(
                            icon: Icons.folder_open_rounded,
                            label:
                                'فایل ها و تصاویر بررسی شده: ${Fa.num(report.scannedFiles)}',
                          ),
                        ],
                      ),
                      if (security != null &&
                          security.lastMessage.isNotEmpty) ...<Widget>[
                        const SizedBox(height: AppMetrics.space3),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppMetrics.space3,
                            vertical: AppMetrics.space2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surfaceHigh,
                            borderRadius: BorderRadius.circular(
                              AppMetrics.radiusMd,
                            ),
                            border: Border.all(color: colors.border),
                          ),
                          child: Text(
                            Fa.num(security.lastMessage),
                            style: TextStyle(
                              fontSize: AppMetrics.fontSmall,
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: AppMetrics.space3),
                      if (security != null) ...<Widget>[
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: AnimatedBuilder(
                            animation: security.allowlist,
                            builder: (BuildContext context, Widget? child) {
                              final int count = security.allowlist.paths.length;
                              return OutlinedButton.icon(
                                key: const ValueKey<String>(
                                  'security-allowlist-button',
                                ),
                                icon: const Icon(
                                  Icons.shield_outlined,
                                  size: AppMetrics.iconSm,
                                ),
                                label: Text(
                                  count == 0
                                      ? 'معاف از اسکن'
                                      : 'معاف از اسکن (${Fa.num(count)})',
                                ),
                                onPressed: () =>
                                    _showAllowlist(context, security.allowlist),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: AppMetrics.space2),
                      ],
                      if (danger) ...<Widget>[
                        for (final SecurityThreat item
                            in report.threats) ...<Widget>[
                          _ThreatCard(
                            item: item,
                            security: security,
                            toasts: toasts,
                          ),
                          const SizedBox(height: AppMetrics.space2),
                        ],
                      ],
                      Container(
                        key: const ValueKey<String>(
                          'security-auto-link-protection-card',
                        ),
                        padding: const EdgeInsets.all(AppMetrics.space3),
                        decoration: BoxDecoration(
                          color: colors.surfaceHigh,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusMd,
                          ),
                          border: Border.all(
                            color: colors.success.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Icon(
                              Icons.shield_rounded,
                              size: AppMetrics.iconMd,
                              color: colors.success,
                            ),
                            const SizedBox(width: AppMetrics.space2),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    'حفاظت خودکار از لینک ها و وب گردی فعال است',
                                    style: TextStyle(
                                      fontSize: AppMetrics.fontSmall,
                                      fontWeight: FontWeight.w700,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: AppMetrics.space1),
                                  Text(
                                    'هرگونه لینک تروجانی، فیشینگ یا دانلود مشکوک بدون نیاز به بررسی دستی، در لحظه مسدود و در تلگرام گزارش می شود.',
                                    style: TextStyle(
                                      fontSize: AppMetrics.fontCaption,
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (Platform.isAndroid &&
                          !report.storageAccessGranted &&
                          security != null) ...<Widget>[
                        const SizedBox(height: AppMetrics.space2),
                        Container(
                          key: const ValueKey<String>(
                            'security-storage-access-card',
                          ),
                          padding: const EdgeInsets.all(AppMetrics.space3),
                          decoration: BoxDecoration(
                            color: colors.primarySoft,
                            borderRadius: BorderRadius.circular(
                              AppMetrics.radiusMd,
                            ),
                            border: Border.all(
                              color: colors.primary.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Icon(
                                    Icons.admin_panel_settings_rounded,
                                    size: AppMetrics.iconMd,
                                    color: colors.primary,
                                  ),
                                  const SizedBox(width: AppMetrics.space2),
                                  Expanded(
                                    child: Text(
                                      'دسترسی به پوشه دانلودها برای اسکن',
                                      style: TextStyle(
                                        fontSize: AppMetrics.fontSmall,
                                        fontWeight: FontWeight.w800,
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppMetrics.space1),
                              Text(
                                'برای اسکن فایل های دانلودی، پوشه موردنظر را در انتخابگر سیستم اندروید انتخاب کنید؛ آمبرلا به کل حافظه دسترسی نمی خواهد. تمام بررسی ها کاملاً محلی انجام می شود و هیچ فایلی به سرور ارسال نمی شود.',
                                style: TextStyle(
                                  fontSize: AppMetrics.fontCaption,
                                  color: colors.textSecondary,
                                  height: 1.5,
                                ),
                              ),
                              const SizedBox(height: AppMetrics.space2),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: OutlinedButton.icon(
                                  key: const ValueKey<String>(
                                    'security-storage-access-button',
                                  ),
                                  icon: const Icon(
                                    Icons.folder_open_rounded,
                                    size: AppMetrics.iconSm,
                                  ),
                                  label: const Text('انتخاب پوشه برای اسکن'),
                                  onPressed: () => unawaited(
                                    security.requestStorageScanAccess(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else if (report.storageAccessGranted &&
                          security != null) ...<Widget>[
                        const SizedBox(height: AppMetrics.space2),
                        Container(
                          key: const ValueKey<String>(
                            'security-storage-access-active-card',
                          ),
                          padding: const EdgeInsets.all(AppMetrics.space3),
                          decoration: BoxDecoration(
                            color: colors.surfaceHigh,
                            borderRadius: BorderRadius.circular(
                              AppMetrics.radiusMd,
                            ),
                            border: Border.all(
                              color: colors.success.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                Icons.verified_user_rounded,
                                size: AppMetrics.iconMd,
                                color: colors.success,
                              ),
                              const SizedBox(width: AppMetrics.space2),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      'دسترسی کامل مدیریت فایل فعال است',
                                      style: TextStyle(
                                        fontSize: AppMetrics.fontSmall,
                                        fontWeight: FontWeight.w700,
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: AppMetrics.space1),
                                    Text(
                                      'اسکن عمیق و پاکسازی خودکار فایل های دانلودی با رعایت سپر امنیتی گوگل پلی و بدون ارسال فایل به سرور فعال است.',
                                      style: TextStyle(
                                        fontSize: AppMetrics.fontCaption,
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: AppMetrics.space3),
                      if (!danger)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppMetrics.space2,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              const SecurityShieldLogo(
                                danger: false,
                                size: AppMetrics.iconBoxHero,
                              ),
                              const SizedBox(height: AppMetrics.space2),
                              Text(
                                'هیچ بدافزار یا وی پی ان ناسازگاری یافت نشد',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: AppMetrics.fontBody,
                                  fontWeight: FontWeight.w700,
                                  color: colors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: AppMetrics.space2),
                              Text(
                                'پایش لحظه ای برنامه های نصب شده، لینک های تروجانی و فایل های دانلودی به طور خودکار در پس زمینه فعال است.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: AppMetrics.fontSmall,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (neutralized.isNotEmpty) ...<Widget>[
                        const SizedBox(height: AppMetrics.space2),
                        Text(
                          'موارد حذف یا مسدودشده اخیر (ارسال شده به تلگرام)',
                          style: TextStyle(
                            fontSize: AppMetrics.fontSmall,
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppMetrics.space2),
                        for (final NeutralizedSecurityEvent ev
                            in neutralized.take(6)) ...<Widget>[
                          _NeutralizedCard(event: ev),
                          const SizedBox(height: AppMetrics.space2),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppMetrics.space3),
              Wrap(
                spacing: AppMetrics.space2,
                runSpacing: AppMetrics.space2,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: const ValueKey<String>('security-rescan-button'),
                    icon: const Icon(
                      Icons.radar_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: Text(
                      security?.scanning ?? false
                          ? 'در حال اسکن...'
                          : 'اسکن فوری',
                    ),
                    onPressed: security == null || security.scanning
                        ? null
                        : () => security.scanNow(silent: false),
                  ),
                  if (danger && security != null)
                    FilledButton.icon(
                      key: const ValueKey<String>(
                        'security-remediate-all-button',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.danger,
                        foregroundColor: colors.onPrimary,
                      ),
                      icon: const Icon(
                        Icons.cleaning_services_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      label: const Text('پاکسازی همه'),
                      onPressed: security.remediating
                          ? null
                          : () async {
                              final SecurityScanResult after = await security
                                  .remediateAll();
                              if (toasts != null) {
                                if (after.clean) {
                                  toasts.success(
                                    'دستگاه پاکسازی شد',
                                    'اکنون می توانید با خیال راحت به آمبرلا متصل شوید.',
                                  );
                                } else {
                                  toasts.warning(
                                    'نیاز به تایید حذف',
                                    Fa.num(security.lastMessage),
                                  );
                                }
                              }
                            },
                    ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('بستن'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThreatCard extends StatelessWidget {
  const _ThreatCard({
    required this.item,
    required this.security,
    required this.toasts,
  });

  final SecurityThreat item;
  final SecurityScannerController? security;
  final ToastController? toasts;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final String btnLabel = item.remediationKind == 'vpn_settings'
        ? 'توقف فیلترشکن / تنظیمات وی پی ان'
        : (item.packageName.isNotEmpty
              ? 'حذف برنامه از دستگاه'
              : 'حذف فوری فایل');
    return Container(
      padding: const EdgeInsets.all(AppMetrics.space3),
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppMetrics.radiusButton),
        border: Border.all(color: colors.danger.withValues(alpha: 0.42)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                item.isConflictingVpn
                    ? Icons.vpn_lock_rounded
                    : Icons.bug_report_rounded,
                size: AppMetrics.iconMd,
                color: colors.danger,
              ),
              const SizedBox(width: AppMetrics.space2),
              Expanded(
                child: Wrap(
                  spacing: AppMetrics.space2,
                  runSpacing: AppMetrics.space1,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      Fa.num(item.name),
                      style: TextStyle(
                        fontSize: AppMetrics.fontBody,
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppMetrics.space2,
                        vertical: AppMetrics.space1,
                      ),
                      decoration: BoxDecoration(
                        color: colors.danger.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusSm,
                        ),
                      ),
                      child: Text(
                        item.categoryLabelFa,
                        style: TextStyle(
                          fontSize: AppMetrics.fontCaption,
                          fontWeight: FontWeight.w700,
                          color: colors.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.space2),
          Text(
            Fa.num(item.detail),
            style: TextStyle(
              fontSize: AppMetrics.fontSmall,
              color: colors.textSecondary,
            ),
          ),
          if (item.target.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppMetrics.space2),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                item.target,
                style: TextStyle(
                  fontSize: AppMetrics.fontCaption,
                  fontFamily: 'monospace',
                  color: colors.textSecondary,
                ),
              ),
            ),
          ],
          const SizedBox(height: AppMetrics.space3),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton.icon(
              key: ValueKey<String>('security-remediate-${item.key}'),
              style: FilledButton.styleFrom(
                backgroundColor: colors.danger,
                foregroundColor: colors.onPrimary,
              ),
              icon: Icon(
                item.remediationKind == 'vpn_settings'
                    ? Icons.settings_ethernet_rounded
                    : Icons.delete_forever_rounded,
                size: AppMetrics.iconSm,
              ),
              label: Text(btnLabel),
              onPressed: security == null || security!.remediating
                  ? null
                  : () async {
                      final RemediationResult res = await security!
                          .remediateThreat(item);
                      if (toasts != null) {
                        if (res.ok) {
                          toasts!.success(
                            'تهدید برطرف شد',
                            Fa.num(res.message),
                          );
                        } else {
                          toasts!.warning(
                            'تکمیل حذف در سیستم عامل',
                            Fa.num(res.message),
                          );
                        }
                      }
                    },
            ),
          ),
        ],
      ),
    );
  }
}

class _NeutralizedCard extends StatelessWidget {
  const _NeutralizedCard({required this.event});

  final NeutralizedSecurityEvent event;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(AppMetrics.space3),
      decoration: BoxDecoration(
        color: colors.success.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: colors.success.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                event.action == 'blocked_connection'
                    ? Icons.link_off_rounded
                    : Icons.delete_sweep_rounded,
                size: AppMetrics.iconSm,
                color: colors.success,
              ),
              const SizedBox(width: AppMetrics.space2),
              Expanded(
                child: Wrap(
                  spacing: AppMetrics.space2,
                  runSpacing: AppMetrics.space1,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      Fa.num(event.name),
                      style: TextStyle(
                        fontSize: AppMetrics.fontSmall,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppMetrics.space2,
                        vertical: AppMetrics.space1,
                      ),
                      decoration: BoxDecoration(
                        color: colors.success.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusSm,
                        ),
                      ),
                      child: Text(
                        event.actionLabelFa,
                        style: TextStyle(
                          fontSize: AppMetrics.fontCaption,
                          fontWeight: FontWeight.w700,
                          color: colors.success,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (event.target.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppMetrics.space1),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                event.target,
                style: TextStyle(
                  fontSize: AppMetrics.fontCaption,
                  fontFamily: 'monospace',
                  color: colors.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.space3,
        vertical: AppMetrics.space1,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceHigh,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: AppMetrics.iconXs, color: colors.textSecondary),
          const SizedBox(width: AppMetrics.space2),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: AppMetrics.fontSmall,
                color: colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AllowlistSection extends StatelessWidget {
  const _AllowlistSection({required this.allowlist});

  final SecurityAllowlist allowlist;

  static String _nameOf(String path) {
    final List<String> parts = path
        .split(RegExp(r'[\\/]'))
        .where((String s) => s.isNotEmpty)
        .toList(growable: false);
    return parts.isEmpty ? path : parts.last;
  }

  static bool _looksLikeFile(String path) => _nameOf(path).contains('.');

  Future<void> _addFiles(ToastController? toasts) async {
    try {
      final List<PlatformFile> picked = await FilePicker.pickFiles(
        dialogTitle: 'انتخاب فایل برای معاف از اسکن سپر امنیتی',
      );
      if (picked.isEmpty) return;
      int added = 0;
      for (final String? path in picked.map((PlatformFile file) => file.path)) {
        if (path != null && path.isNotEmpty && await allowlist.add(path)) {
          added++;
        }
      }
      if (added > 0) {
        toasts?.success('معاف شد', '$added فایل از اسکن سپر امنیتی معاف شد.');
      } else {
        toasts?.info('تغییری نشد', 'این فایل ها از قبل معاف بوده اند.');
      }
    } catch (_) {
      toasts?.warning('انتخاب فایل ناموفق بود', 'دسترسی فایل را بررسی کنید.');
    }
  }

  Future<void> _addFolder(ToastController? toasts) async {
    try {
      final String? dir = await FilePicker.getDirectoryPath(
        dialogTitle: 'انتخاب پوشه برای معاف از اسکن سپر امنیتی',
      );
      if (dir == null || dir.isEmpty) return;
      final bool added = await allowlist.add(dir);
      if (added) {
        toasts?.success('پوشه معاف شد', '${_nameOf(dir)} از اسکن معاف شد.');
      } else {
        toasts?.info('تغییری نشد', 'این پوشه از قبل معاف است.');
      }
    } catch (_) {
      toasts?.warning('انتخاب پوشه ناموفق بود', 'دسترسی پوشه را بررسی کنید.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final ToastController? toasts = context.maybeRead<ToastController>();
    return AnimatedBuilder(
      animation: allowlist,
      builder: (BuildContext context, Widget? child) {
        final List<String> items = allowlist.paths;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'مسیرهای معاف از اسکن',
              style: TextStyle(
                fontSize: AppMetrics.fontSmall,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: AppMetrics.space1),
            Text(
              'فایل یا پوشه ای که اینجا باشد، سپر امنیتی آن را اسکن و حذف نمی کند. '
              'فقط مواردی که خودتان انتخاب کنید معاف می شوند.',
              style: TextStyle(
                fontSize: AppMetrics.fontSmall,
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: AppMetrics.space2),
            Wrap(
              spacing: AppMetrics.space2,
              runSpacing: AppMetrics.space2,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const ValueKey<String>('security-allow-file-button'),
                  icon: const Icon(
                    Icons.insert_drive_file_outlined,
                    size: AppMetrics.iconSm,
                  ),
                  label: const Text('افزودن فایل'),
                  onPressed: () => _addFiles(toasts),
                ),
                OutlinedButton.icon(
                  key: const ValueKey<String>('security-allow-folder-button'),
                  icon: const Icon(
                    Icons.folder_open_rounded,
                    size: AppMetrics.iconSm,
                  ),
                  label: const Text('افزودن پوشه'),
                  onPressed: () => _addFolder(toasts),
                ),
              ],
            ),
            const SizedBox(height: AppMetrics.space2),
            if (items.isEmpty)
              Text(
                'هنوز موردی معاف نشده است.',
                style: TextStyle(
                  fontSize: AppMetrics.fontSmall,
                  color: colors.textSecondary,
                ),
              )
            else
              for (final String path in items) ...<Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      _looksLikeFile(path)
                          ? Icons.insert_drive_file_outlined
                          : Icons.folder_outlined,
                      size: AppMetrics.iconSm,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(width: AppMetrics.space2),
                    Expanded(
                      child: Tooltip(
                        message: path,
                        child: Text(
                          _nameOf(path),
                          style: TextStyle(
                            fontSize: AppMetrics.fontSmall,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'حذف از معاف ها',
                      icon: const Icon(
                        Icons.close_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      onPressed: () => allowlist.remove(path),
                    ),
                  ],
                ),
              ],
          ],
        );
      },
    );
  }
}
