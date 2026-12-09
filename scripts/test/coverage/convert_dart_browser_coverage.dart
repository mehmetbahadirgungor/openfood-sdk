import 'dart:convert';
import 'dart:io';

import 'package:coverage/coverage.dart';

Future<void> main(List<String> args) async {
  final trace = (jsonDecode(await File(args[0]).readAsString()) as List)
      .cast<Map<String, dynamic>>();
  final compiled = File(args[1]).absolute;
  final source = await compiled.readAsString();
  final sourceMap = await File('${compiled.path}.map').readAsString();
  final config = File(args[2]).absolute;
  final packages = (jsonDecode(await config.readAsString())['packages'] as List)
      .map((record) {
        final root = record['rootUri'] as String;
        final directory = config.uri.resolve(
          root.endsWith('/') ? root : '$root/',
        );
        return (
          name: record['name'] as String,
          source: directory.resolve(record['packageUri'] as String),
        );
      });

  final report = await parseChromeCoverage(
    trace,
    (_) async => source,
    (_) async => sourceMap,
    (location, _) async {
      final uri = compiled.uri.resolve(location);
      if (uri.scheme == 'package') return uri;
      for (final package in packages) {
        if (uri.toString().startsWith(package.source.toString())) {
          final relative = uri.toString().substring(
            package.source.toString().length,
          );
          return Uri.parse('package:${package.name}/$relative');
        }
      }
      return null;
    },
  );
  await File(args[3]).writeAsString(jsonEncode(report));
}
