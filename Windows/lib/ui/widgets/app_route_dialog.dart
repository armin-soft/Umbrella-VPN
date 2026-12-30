import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../platform/native.dart';
import 'common.dart';

class AppRouteDialog extends StatefulWidget {
  const AppRouteDialog({super.key, this.initial});
  final AppRouteRule? initial;
  @override
  State<AppRouteDialog> createState() => _AppRouteDialogState();
}

class _AppRouteDialogState extends State<AppRouteDialog> {
  late String _process;
  late AppRouteAction action;
  String? error;

  @override
  void initState() {
    super.initState();
    _process = widget.initial?.process ?? '';
    action = widget.initial?.action ?? AppRouteAction.proxy;
  }

  Future<void> _pickInstalledApp() async {
    playUiClick(context);
    final NativeBridge native =
        context.maybeRead<NativeBridge>() ?? NativeBridge();
    final InstalledAppInfo? chosen = await showDialog<InstalledAppInfo>(
      context: context,
      builder: (_) => _InstalledAppsPickerDialog(native: native),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _process = chosen.ruleTarget;
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('قانون برنامه'),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AppMetrics.dialogMaxWidth),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            InputDecorator(
              key: const ValueKey<String>('app-route-selected-app'),
              decoration: InputDecoration(
                labelText: 'برنامه انتخاب شده',
                errorText: error,
              ),
              child: Text(
                _process.isEmpty ? 'هنوز برنامه ای انتخاب نشده است' : _process,
                textDirection: TextDirection.ltr,
                style: _process.isEmpty
                    ? Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: context.colors.textSecondary)
                    : null,
              ),
            ),
            const SizedBox(height: AppMetrics.space2),
            OutlinedButton.icon(
              key: const ValueKey<String>('app-route-pick-installed'),
              onPressed: _pickInstalledApp,
              icon: const Icon(Icons.apps_rounded, size: AppMetrics.iconSm),
              label: const Text('انتخاب از برنامه های نصب شده'),
            ),
            const SizedBox(height: AppMetrics.space3),
            DropdownButtonFormField<AppRouteAction>(
              initialValue: action,
              isExpanded: true,
              dropdownColor: context.colors.surface,
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              decoration: const InputDecoration(labelText: 'عملکرد مسیر'),
              onTap: () => playUiClick(context),
              items: <DropdownMenuItem<AppRouteAction>>[
                for (final AppRouteAction value in AppRouteAction.values)
                  DropdownMenuItem<AppRouteAction>(
                    value: value,
                    child: Text(value.label),
                  ),
              ],
              onChanged: (AppRouteAction? value) {
                playUiClick(context);
                if (value != null) setState(() => action = value);
              },
            ),
            const SizedBox(height: AppMetrics.space3),
            Text(
              'برنامه را از فهرست برنامه های نصب شده انتخاب کنید. نام برنامه همه پردازش های هم نام را شامل می شود.',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: withUiClick(context, () => Navigator.of(context).pop()),
        child: const Text('انصراف'),
      ),
      FilledButton(
        onPressed: withUiClick(context, () {
          final AppRouteRule rule = AppRouteRule(
            process: _process.trim(),
            action: action,
            enabled: widget.initial?.enabled ?? true,
          );
          if (rule.validationError != null) {
            setState(() => error = rule.validationError);
            return;
          }
          Navigator.of(context).pop(rule);
        }),
        child: const Text('ذخیره قانون'),
      ),
    ],
  );
}

class _InstalledAppsPickerDialog extends StatefulWidget {
  const _InstalledAppsPickerDialog({required this.native});

  final NativeBridge native;

  @override
  State<_InstalledAppsPickerDialog> createState() =>
      _InstalledAppsPickerDialogState();
}

class _InstalledAppsPickerDialogState
    extends State<_InstalledAppsPickerDialog> {
  final TextEditingController _search = TextEditingController();
  List<InstalledAppInfo> _apps = <InstalledAppInfo>[];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final List<InstalledAppInfo> items = await widget.native.installedApps();
      if (!mounted) return;
      setState(() {
        _apps = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors c = context.colors;
    final String q = _query.trim().toLowerCase();
    final List<InstalledAppInfo> filtered = q.isEmpty
        ? _apps
        : _apps
              .where(
                (InstalledAppInfo a) =>
                    a.name.toLowerCase().contains(q) ||
                    a.processName.toLowerCase().contains(q) ||
                    a.publisher.toLowerCase().contains(q),
              )
              .toList(growable: false);

    return AlertDialog(
      title: const Text('انتخاب برنامه نصب شده یا در حال اجرا'),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: AppMetrics.dialogMaxWidth,
          maxHeight: MediaQuery.sizeOf(context).height * 0.6,
        ),
        child: SizedBox(
          width: AppMetrics.dialogMaxWidth,
          height: AppMetrics.controlMaxWidth,
          child: Column(
            children: <Widget>[
              TextField(
                key: const ValueKey<String>('installed-apps-search'),
                controller: _search,
                onChanged: (String v) => setState(() => _query = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: 'جست و جوی نام برنامه یا فایل اجرایی...',
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
              const SizedBox(height: AppMetrics.space3),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : filtered.isEmpty
                    ? Center(
                        child: Text(
                          'برنامه ای مطابق جست و جو یافت نشد.',
                          style: TextStyle(color: c.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) =>
                            Divider(height: 1, color: c.border),
                        itemBuilder: (BuildContext ctx, int index) {
                          final InstalledAppInfo app = filtered[index];
                          return ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              radius: 16,
                              backgroundColor: app.running
                                  ? c.success.withValues(alpha: 0.14)
                                  : c.surfaceHigh,
                              child: Icon(
                                app.running
                                    ? Icons.play_circle_fill_rounded
                                    : Icons.apps_rounded,
                                size: 18,
                                color: app.running
                                    ? c.success
                                    : c.textSecondary,
                              ),
                            ),
                            title: Text(
                              app.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                app.processName +
                                    (app.publisher.isNotEmpty
                                        ? ' · ${app.publisher}'
                                        : ''),
                                style: TextStyle(
                                  fontSize: AppMetrics.fontSmall,
                                  color: c.textSecondary,
                                ),
                              ),
                            ),
                            trailing: app.running
                                ? Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: AppMetrics.space2,
                                      vertical: AppMetrics.space1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.success.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(
                                        AppMetrics.radiusSm,
                                      ),
                                    ),
                                    child: Text(
                                      'در حال اجرا',
                                      style: TextStyle(
                                        fontSize: AppMetrics.fontMicro,
                                        fontWeight: FontWeight.w700,
                                        color: c.success,
                                      ),
                                    ),
                                  )
                                : null,
                            onTap: () => Navigator.of(ctx).pop(app),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('بستن'),
        ),
      ],
    );
  }
}
