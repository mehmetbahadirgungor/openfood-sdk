import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:openfood/openfood.dart';

import 'pantry_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final client = await OpenFoodClient.create(
    providers: const [PantryProvider()],
  );
  try {
    final first = await client.search(
      'oats',
      options: QueryOptions(pageSize: 1),
    );
    if (first.items.single.primary.name != 'Rolled oats' ||
        !first.hasNextPage) {
      throw StateError('Unexpected pantry search or pagination state');
    }
    final second = await first.nextPage();
    if (second?.items.single.primary.name != 'Steel-cut oats') {
      throw StateError('Unexpected second pantry page');
    }
    final result = await client.getById(
      'PAN-001',
      provider: PantryProvider.providerId,
    );
    if (result.items.single.primary.name != 'Rolled oats') {
      throw StateError('Unexpected pantry record lookup');
    }
    const resultText = 'PASS Flutter iOS installed OpenFood consumer';
    await File('${Directory.systemTemp.path}/openfood-m12-ios.txt')
        .writeAsString('$resultText\n', flush: true);
    runApp(const MaterialApp(home: Text(resultText)));
  } finally {
    await client.close();
  }
}
