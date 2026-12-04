import 'package:openfood/openfood.dart';

Future<void> main() async {
  final client = await OpenFoodClient.create();
  try {
    if ((await client.providers).isNotEmpty ||
        await client.lifecycle != ClientLifecycle.created) {
      throw StateError(
        'The core archive did not open an empty provider registry.',
      );
    }
    final grams = client.convertUnit(2, from: Unit.kilogram, to: Unit.gram);
    if (grams != 2000)
      throw StateError('The bundled core library did not convert units.');
    print('PASS core-only Dart archive');
  } finally {
    await client.close();
  }
}
