import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';

Future<void> main() async {
  final client = await OpenFoodClient.create(
    providers: [
      await OpenFoodFactsProvider.fromPackage(
        userAgent: 'MyApp/1.0 (me@example.com)',
      ),
    ],
  );
  try {
    final result = await client.getByBarcode(
      '3017620422003',
      options: QueryOptions(profile: DataProfile.nutrition),
    );
    for (final group in result.items) {
      final energy = group.primary.nutrition?.per100g?.energyKcal;
      print('${group.primary.name}: ${energy?.value} kcal per 100 g');
    }
  } finally {
    await client.close();
  }
}
