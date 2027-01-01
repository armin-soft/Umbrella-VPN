import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/persian.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/toast_controller.dart';
import '../../vpn/vpn_controller.dart';
import 'common.dart';
import 'content_control.dart';
import 'lan_sharing_dialog.dart';

class QuickConnectionPanel extends StatelessWidget {
  const QuickConnectionPanel({
    super.key,
    required this.enabled,
    this.onClose,
  });

  final bool enabled;
  final VoidCallback? onClose;

  Future<void> _toggleLanSharing(
    SettingsController settings,
    VpnController vpn,
    bool value,
  ) async {
    await settings.setAllowConnectionFromLan(value);
    if (vpn.status.active) vpn.scheduleLiveReload();
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final SettingsController settings = context.watch<SettingsController>();
    final AuthController? auth = context.maybeWatch<AuthController>();
    final VpnController vpn = context.read<VpnController>();
    final ToastController toasts = context.read<ToastController>();
    final AppSettings cfg = settings.settings;
    final Color explanationTone = colors.info;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AppMetrics.dialogMaxWidth),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.space4,
              AppMetrics.space2,
              AppMetrics.space2,
              AppMetrics.space3,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: SectionHeader(
                    icon: Icons.tune_rounded,
                    title: 'تنظیمات اتصال',
                    subtitle: auth != null
                        ? 'تونل کامل، اشتراک گذاری شبکه محلی و کنترل محتوا'
                        : 'تونل کامل و اشتراک گذاری شبکه محلی',
                    trailing: Pill(
                      label: 'تونل کامل',
                      icon: Icons.shield_rounded,
                      color: colors.primary,
                      dense: true,
                    ),
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    key: const ValueKey<String>('quick-settings-close'),
                    tooltip: Fa.num('بستن تنظیمات اتصال'),
                    onPressed: withUiClick(context, onClose),
                    icon: const Icon(Icons.close_rounded),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.border),
          Padding(
            padding: const EdgeInsets.all(AppMetrics.space4),
            child: Container(
              key: const ValueKey<String>('connection-mode-tun-only'),
              padding: const EdgeInsets.all(AppMetrics.space3),
              decoration: BoxDecoration(
                color: explanationTone.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                border: Border.all(
                  color: explanationTone.withValues(alpha: 0.22),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(Icons.shield_rounded, color: explanationTone, size: AppMetrics.iconSm),
                  const SizedBox(width: AppMetrics.space2),
                  Expanded(
                    child: Text(
                      Fa.num('همه ترافیک دستگاه فقط از تونل کامل عبور می کند؛ در صورت آماده نشدن تونل اتصال برقرار نمی شود.'),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: colors.textPrimary,
                            height: 1.5,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: colors.border),
          Padding(
            padding: const EdgeInsets.all(AppMetrics.space4),
            child: AnchoredSelectField<SelectionMode>(
              key: const ValueKey<String>('quick-selection-mode'),
              label: 'حالت اتصال (پروکسی پیش‌فرض)',
              leadingIcon: Icons.alt_route_rounded,
              value: SelectionModeList.visible.contains(cfg.selectionMode)
                  ? cfg.selectionMode
                  : SelectionMode.auto,
              enabled: enabled && !vpn.status.busy,
              options: <SelectOption<SelectionMode>>[
                for (final SelectionMode mode in SelectionModeList.visible)
                  SelectOption<SelectionMode>(
                    value: mode,
                    label: mode.label,
                    subtitle: mode.description,
                    icon: mode.icon,
                  ),
              ],
              onChanged: (SelectionMode picked) async {
                await settings.setSelectionMode(picked);
                if (vpn.status.active) {
                  vpn.scheduleLiveReload();
                }
              },
            ),
          ),
          if (cfg.chain.position != ChainPosition.off &&
              cfg.chain.transport == ChainTransport.psiphon) ...<Widget>[
            Divider(height: 1, color: colors.border),
            Padding(
              padding: const EdgeInsets.all(AppMetrics.space4),
              child: AnchoredSelectField<String>(
                key: const ValueKey<String>('quick-psiphon-country'),
                label: 'کشور سایفون',
                value: cfg.chain.psiphonRegion,
                enabled: enabled && !vpn.status.busy,
                leadingIcon: Icons.public_rounded,
                options: <SelectOption<String>>[
                  for (final String region in ChainSettings.regions)
                    SelectOption<String>(value: region, label: ChainSettings.regionLabel(region)),
                ],
                onChanged: (String region) async {
                  if (region == settings.settings.chain.psiphonRegion) return;
                  try {
                    await settings.setChain(settings.settings.chain.copyWith(psiphonRegion: region));
                    if (vpn.status.active) vpn.scheduleLiveReload();
                  } catch (_) {
                    toasts.error('تغییر کشور سایفون ناموفق بود');
                  }
                },
              ),
            ),
          ],
          Divider(height: 1, color: colors.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.space3,
              AppMetrics.space2,
              AppMetrics.space3,
              AppMetrics.space2,
            ),
            child: ToggleRow(
              key: const ValueKey<String>('national-internet-toggle'),
              icon: Icons.shield_rounded,
              title: 'حالت اینترنت ملی',
              value: cfg.antiShutdownMode,
              onChanged: (bool value) async {
                await settings.setAntiShutdownMode(value);
                if (vpn.status.active) vpn.scheduleLiveReload();
              },
            ),
          ),
          Divider(height: 1, color: colors.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.space3,
              AppMetrics.space2,
              AppMetrics.space3,
              AppMetrics.space2,
            ),
            child: ToggleRow(
              key: const ValueKey<String>('emergency-client-toggle'),
              icon: Icons.emergency_rounded,
              title: 'کلاینت اضطراری',
              value: cfg.emergencyClientEnabled,
              onChanged: (bool value) async {
                await settings.setEmergencyClientEnabled(value);
              },
            ),
          ),
          Divider(height: 1, color: colors.border),
          _LanSharingRow(
            shared: cfg.allowConnectionFromLan,
            port: cfg.lanSharingPort,
            enabled: enabled,
            onOpenQr: () => LanSharingDialog.show(context),
            onToggle: (bool value) =>
                _toggleLanSharing(settings, vpn, value),
          ),
          if (auth != null) ...<Widget>[
            Divider(height: 1, color: colors.border),
            const Padding(
              padding: EdgeInsets.fromLTRB(
                AppMetrics.space3,
                AppMetrics.space2,
                AppMetrics.space3,
                AppMetrics.space2,
              ),
              child: ContentControlCard(),
            ),
          ],
          const SizedBox(height: AppMetrics.space2),
        ],
      ),
    );
  }
}

class _LanSharingRow extends StatelessWidget {
  const _LanSharingRow({
    required this.shared,
    required this.port,
    required this.enabled,
    required this.onOpenQr,
    required this.onToggle,
  });

  final bool shared;
  final int port;
  final bool enabled;
  final VoidCallback onOpenQr;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppMetrics.space3,
        AppMetrics.space2,
        AppMetrics.space3,
        AppMetrics.space2,
      ),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double scale = MediaQuery.textScalerOf(context)
              .scale(1)
              .clamp(1.0, 2.0)
              .toDouble();
          final bool showQrButton = constraints.maxWidth / scale >= 400;
          return Material(
        color: colors.surfaceHigh.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          key: const ValueKey<String>('quick-lan-row'),
          contentPadding: const EdgeInsetsDirectional.only(
            start: AppMetrics.space3,
            end: AppMetrics.space2,
          ),
          leading: IconSquare(
            icon: Icons.wifi_tethering_rounded,
            color: shared ? colors.primary : colors.textSecondary,
            size: AppMetrics.iconBoxSm,
            radius: AppMetrics.radiusSm,
          ),
          title: Text(
            Fa.num('اشتراک گذاری اتصال'),
          ),
          subtitle: Text(
            shared
                ? 'فعال روی پورت ${Fa.num(port)} در شبکه محلی'
                : 'اشتراک اینترنت با دستگاه های هم شبکه',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: shared ? colors.primary : colors.textSecondary,
                ),
          ),
          onTap: withUiClick(context, onOpenQr),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (showQrButton) ...<Widget>[
              Material(
                color: shared
                    ? colors.primary.withValues(alpha: 0.16)
                    : colors.surfaceHigh.withValues(alpha: 0.8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                  side: BorderSide(
                    color: shared
                        ? colors.primary.withValues(alpha: 0.35)
                        : colors.border,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: IconButton(
                  key: const ValueKey<String>('quick-lan-qr-button'),
                  tooltip: Fa.num('رمزینه تصویری اشتراک گذاری'),
                  onPressed: withUiClick(context, onOpenQr),
                  icon: Icon(
                    Icons.qr_code_2_rounded,
                    color: shared ? colors.primary : colors.textSecondary,
                  ),
                ),
              ),
              SizedBox(
                height: AppMetrics.space6,
                child: VerticalDivider(
                  width: AppMetrics.space3,
                  color: colors.border,
                ),
              ),
              ],
              Switch.adaptive(
                key: const ValueKey<String>('quick-lan-switch'),
                value: shared,
                onChanged: enabled ? withUiClickValue(context, onToggle) : null,
              ),
            ],
          ),
        ),
          );
        },
      ),
    );
  }
}
