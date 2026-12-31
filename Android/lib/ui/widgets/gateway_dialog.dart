import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/persian.dart';
import '../../core/theme.dart';
import '../../state/auth_controller.dart';
import '../../state/toast_controller.dart';
import 'common.dart';

Future<void> showGatewayDialog(BuildContext context) async {
  final AuthController auth = context.read<AuthController>();
  final String? value = await showDialog<String>(
    context: context,
    builder: (BuildContext dialogContext) =>
        _GatewayDialog(initialValue: auth.gatewayBase),
  );
  if (value == null || !context.mounted) {
    return;
  }
  final ToastController toasts = context.read<ToastController>();
  await auth.setGatewayBase(value);
  if (auth.error.isNotEmpty) {
    toasts.error('نشانی درگاه ذخیره نشد', auth.error);
    return;
  }
  final bool ok = await auth.testGateway();
  if (!context.mounted) {
    return;
  }
  if (ok) {
    toasts.success('نشانی درگاه ذخیره شد', auth.gatewayHost);
  } else {
    toasts.error('درگاه پاسخ نداد', auth.error);
  }
}

class _GatewayDialog extends StatefulWidget {
  const _GatewayDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_GatewayDialog> createState() => _GatewayDialogState();
}

class _GatewayDialogState extends State<_GatewayDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(Fa.num('نشانی درگاه برنامه')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            Fa.num('نشانی کامل درگاه ربات را وارد کنید:'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppMetrics.space2),
          TextField(
            controller: _controller,
            autofocus: true,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(hintText: 'نشانی درگاه ربات'),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: withUiClick(context, () => Navigator.of(context).pop()),
          child: Text(Fa.num('انصراف')),
        ),
        TextButton(
          onPressed: withUiClick(
            context,
            () => Navigator.of(context).pop(_controller.text.trim()),
          ),
          child: Text(Fa.num('ذخیره و بررسی')),
        ),
      ],
    );
  }
}
