import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/persian.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../platform/native.dart';
import '../../state/settings_controller.dart';
import '../../vpn/vpn_controller.dart';
import 'common.dart';

class AdvancedNetworkSettings extends StatelessWidget {
  const AdvancedNetworkSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final SettingsController controller = context.watch<SettingsController>();
    final AppSettings settings = controller.settings;
    final UmbrellaColors colors = context.colors;
    final String perAppMode = settings.perAppProxyMode;
    final List<String> activePackages = perAppMode == 'include'
        ? settings.perAppIncludePackages
        : (perAppMode == 'exclude'
            ? settings.perAppExcludePackages
            : const <String>[]);

    Future<void> selectMode(String next) async {
      playUiClick(context);
      await controller.setPerAppProxy(mode: next);
      if (!context.mounted) return;
      final VpnController vpn = context.read<VpnController>();
      if (vpn.status.active) vpn.scheduleLiveReload();
    }

    const List<(String, String, String)> modeOptions =
        <(String, String, String)>[
      ('off', 'همه', 'تمام برنامه ها از تونل عبور می کنند'),
      ('include', 'فقط انتخابی ها', 'فقط برنامه های انتخابی از تونل عبور می کنند'),
      ('exclude', 'همه به جز', 'همه برنامه ها به جز موارد مستثنی شده از تونل عبور می کنند'),
    ];

    final Widget splitTunnelCard = Container(
      padding: const EdgeInsets.all(AppMetrics.space4),
      decoration: BoxDecoration(
        color: colors.surfaceHigh.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        border: Border.all(
          color: perAppMode != 'off'
              ? colors.info.withValues(alpha: 0.4)
              : colors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              IconSquare(
                icon: Icons.call_split_rounded,
                color: perAppMode != 'off' ? colors.info : colors.primary,
                size: AppMetrics.iconBoxMd,
                radius: AppMetrics.radiusMd,
              ),
              const SizedBox(width: AppMetrics.space3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'مسیریابی برنامه های دستگاه',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: AppMetrics.space1),
                    Text(
                      perAppMode == 'off'
                          ? 'تمام برنامه های دستگاه از تونل عبور می کنند'
                          : perAppMode == 'include'
                              ? Fa.num(
                                  'فقط ${activePackages.length} برنامه انتخابی از تونل عبور می کنند',
                                )
                              : Fa.num(
                                  'همه برنامه ها به جز ${activePackages.length} برنامه مستثنی شده از تونل عبور می کنند',
                                ),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: perAppMode != 'off'
                                ? colors.info
                                : colors.textSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.space3),
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double scale = MediaQuery.textScalerOf(context)
                  .scale(1)
                  .clamp(1.0, 2.0)
                  .toDouble();
              // Three segments cannot keep readable labels in a narrow
              // card or at a large text scale; stack full-width options.
              if (constraints.maxWidth / scale < 420) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (int i = 0; i < modeOptions.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: AppMetrics.space2),
                      SelectionCard(
                        title: modeOptions[i].$2,
                        description: modeOptions[i].$3,
                        selected: perAppMode == modeOptions[i].$1,
                        onTap: () => selectMode(modeOptions[i].$1),
                      ),
                    ],
                  ],
                );
              }
              return SegmentedButton<String>(
                showSelectedIcon: false,
                segments: <ButtonSegment<String>>[
                  for (final (String, String, String) option in modeOptions)
                    ButtonSegment<String>(
                      value: option.$1,
                      label: Text(
                        option.$2,
                        textAlign: TextAlign.center,
                        softWrap: true,
                      ),
                    ),
                ],
                selected: <String>{perAppMode},
                onSelectionChanged: (Set<String> selected) =>
                    selectMode(selected.first),
              );
            },
          ),
          if (perAppMode != 'off') ...<Widget>[
            const SizedBox(height: AppMetrics.space3),
            ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppMetrics.minTouchTarget,
              ),
              child: OutlinedButton.icon(
                icon: const Icon(Icons.apps_rounded, size: AppMetrics.iconSm),
                label: Text(
                  Fa.num(
                    'انتخاب برنامه ها (${activePackages.length})',
                  ),
                ),
                onPressed: withUiClick(
                  context,
                  () => _openInstalledAppsPicker(context, controller, perAppMode),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        splitTunnelCard,
      ],
    );
  }

  Future<void> _openInstalledAppsPicker(
    BuildContext context,
    SettingsController controller,
    String mode,
  ) async {
    final NativeBridge native = context.read<NativeBridge>();
    final List<String> initialSelected = mode == 'include'
        ? controller.settings.perAppIncludePackages
        : controller.settings.perAppExcludePackages;

    final List<String>? result = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: AppMetrics.dialogMaxWidth),
      backgroundColor: context.colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext sheetContext) => _InstalledAppsSheet(
        native: native,
        mode: mode,
        initialSelected: initialSelected.toSet(),
      ),
    );
    if (result == null || !context.mounted) return;
    await controller.setPerAppProxy(
      mode: mode,
      includePackages: mode == 'include' ? result : null,
      excludePackages: mode == 'exclude' ? result : null,
    );
    if (!context.mounted) return;
    final VpnController vpn = context.read<VpnController>();
    if (vpn.status.active) vpn.scheduleLiveReload();
  }
}

class _InstalledAppsSheet extends StatefulWidget {
  const _InstalledAppsSheet({
    required this.native,
    required this.mode,
    required this.initialSelected,
  });

  final NativeBridge native;
  final String mode;
  final Set<String> initialSelected;

  @override
  State<_InstalledAppsSheet> createState() => _InstalledAppsSheetState();
}

class _InstalledAppsSheetState extends State<_InstalledAppsSheet> {
  final TextEditingController _search = TextEditingController();
  late Set<String> _selected;
  List<InstalledAppInfo> _apps = const <InstalledAppInfo>[];
  bool _loading = true;
  bool _showSystem = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selected = Set<String>.of(widget.initialSelected);
    unawaited(_loadApps());
  }

  Future<void> _loadApps() async {
    final List<InstalledAppInfo> apps = await widget.native.getInstalledApps();
    if (!mounted) return;
    setState(() {
      _apps = apps;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    final String q = _query.trim().toLowerCase();
    final List<InstalledAppInfo> filtered = _apps.where((InstalledAppInfo app) {
      if (!_showSystem && app.isSystem && !_selected.contains(app.packageName)) {
        return false;
      }
      if (q.isEmpty) return true;
      return app.name.toLowerCase().contains(q) ||
          app.packageName.toLowerCase().contains(q);
    }).toList();

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.82,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.space4,
            AppMetrics.space4,
            AppMetrics.space4,
            AppMetrics.space4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.mode == 'include'
                          ? 'فقط برنامه های انتخابی از تونل عبور کنند'
                          : 'برنامه های مستثنی شده از تونل',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  FilledButton(
                    onPressed: withUiClick(
                      context,
                      () => Navigator.of(context).pop(_selected.toList()),
                    ),
                    child: Text(Fa.num('ذخیره (${_selected.length})')),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.space3),
              TextField(
                controller: _search,
                onChanged: (String v) => setState(() => _query = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: 'جست و جوی نام برنامه یا نام بسته...',
                ),
              ),
              const SizedBox(height: AppMetrics.space2),
              Row(
                children: <Widget>[
                  Expanded(
                    child: CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('نمایش برنامه های سیستمی'),
                      value: _showSystem,
                      onChanged: withUiClickValue(
                        context,
                        (bool? v) => setState(() => _showSystem = v ?? false),
                      ),
                    ),
                  ),
                  if (_selected.isNotEmpty)
                    TextButton(
                      onPressed: withUiClick(
                        context,
                        () => setState(() => _selected.clear()),
                      ),
                      child: const Text('پاک کردن همه'),
                    ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : filtered.isEmpty
                        ? const Center(
                            child: Text('برنامه ای با این مشخصات پیدا نشد.'),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (BuildContext context, int i) {
                              final InstalledAppInfo app = filtered[i];
                              final bool checked =
                                  _selected.contains(app.packageName);
                              return CheckboxListTile(
                                value: checked,
                                onChanged: withUiClickValue(context, (bool? v) {
                                  setState(() {
                                    if (v ?? false) {
                                      _selected.add(app.packageName);
                                    } else {
                                      _selected.remove(app.packageName);
                                    }
                                  });
                                }),
                                title: Text(app.name),
                                subtitle: Text(
                                  app.packageName,
                                  textDirection: TextDirection.ltr,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(color: colors.textSecondary),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
