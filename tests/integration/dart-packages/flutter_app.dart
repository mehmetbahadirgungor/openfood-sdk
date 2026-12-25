import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:openfood/openfood.dart';

import 'archived_providers.dart' as sdk;
import 'pantry_provider.dart';

/// Reports whether an app with no OpenFood-specific setup can use the packages.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String result;
  try {
    await sdk.verifyArchiveProviders();
    await _verifyDartProvider();
    result = 'PASS Flutter app with OpenFood build hooks';
  } catch (error) {
    result = 'FAIL Flutter app with OpenFood build hooks: $error';
  }
  // Desktop tests read this line from the output, and Android tests from the log.
  // iOS tests read a file from the app container.
  debugPrint(result);
  if (Platform.isLinux || Platform.isMacOS || Platform.isWindows) {
    stdout.writeln(result);
    await stdout.flush();
    exit(result.startsWith('PASS') ? 0 : 1);
  }
  if (Platform.isIOS) {
    await File('${Directory.systemTemp.path}/openfood-flutter.txt')
        .writeAsString('$result\n', flush: true);
  }
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text(result)),
    ),
  );
}

Future<void> _verifyDartProvider() async {
  final client = await OpenFoodClient.create(
    providers: const [PantryProvider()],
  );
  try {
    final first = await client.search(
      'oats',
      options: QueryOptions(pageSize: 1),
    );
    final second = await first.nextPage();
    if (first.items.single.primary.name != 'Rolled oats' ||
        second?.items.single.primary.name != 'Steel-cut oats') {
      throw StateError('Unexpected pages from the Dart provider');
    }
  } finally {
    await client.close();
  }
}
