import 'package:openfood/openfood.dart';
import 'package:openfood_usda/openfood_usda.dart';

Future<void> main() async {
  // DEMO_KEY has low limits. Get a free key at
  // https://fdc.nal.usda.gov/api-key-signup
  const apiKey = String.fromEnvironment(
    'USDA_API_KEY',
    defaultValue: 'DEMO_KEY',
  );
  final client = await OpenFoodClient.create(
    providers: [await UsdaProvider.fromPackage(apiKey: apiKey)],
  );
  try {
    final result = await client.getById(
      '171077',
      provider: 'usda',
      options: QueryOptions(profile: DataProfile.nutrition),
    );
    for (final group in result.items) {
      final protein = group.primary.nutrition?.per100g?.protein;
      print('${group.primary.name}: ${protein?.value} g protein per 100 g');
    }
  } finally {
    await client.close();
  }
}
