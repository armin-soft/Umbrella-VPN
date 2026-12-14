import 'package:flutter/services.dart';

class UmbrellaNative {
  const UmbrellaNative._();

  static const MethodChannel methods =
      MethodChannel('ir.umbrella.app/native');
  static const EventChannel trayEvents = EventChannel('ir.umbrella.app/tray');
}
