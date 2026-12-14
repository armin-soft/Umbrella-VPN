import 'package:yaml/yaml.dart';

import '../core/utils.dart';

class ClashConfig {
  const ClashConfig._();

  static List<String> nodeNames(String raw) {
    try {
      final Object? document = loadYaml(raw);
      if (document is! Map) {
        return <String>[];
      }
      final Object? proxies = document['proxies'];
      if (proxies is! List) {
        return <String>[];
      }
      return <String>[
        for (final Object? item in proxies)
          if (item is Map) JsonX.text(item['name']),
      ].where((String name) => name.isNotEmpty).toList();
    } on Exception {
      return <String>[];
    }
  }

}
