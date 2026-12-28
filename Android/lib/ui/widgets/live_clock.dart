import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/persian.dart';
import '../../core/theme.dart';

class LiveDateTimeLine extends StatelessWidget {
  const LiveDateTimeLine({super.key, this.style});

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final UmbrellaColors colors = context.colors;
    return _LiveLine(style: style ?? Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: colors.textSecondary));
  }
}

class _LiveLine extends StatefulWidget {
  const _LiveLine({this.style});

  final TextStyle? style;

  @override
  State<_LiveLine> createState() => _LiveLineState();
}

class _LiveLineState extends State<_LiveLine> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer _) {
      if (!mounted) {
        return;
      }
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (TickerMode.of(context)) {
      _start();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          Fa.num(Fa.fullDateTime(_now)),
          maxLines: 1,
          style: widget.style,
        ),
      ),
    );
  }
}
