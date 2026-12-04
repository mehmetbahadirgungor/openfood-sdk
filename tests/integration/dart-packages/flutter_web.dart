import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';
import 'package:openfood_usda/openfood_usda.dart';

import 'main.dart';
import 'pantry_provider.dart';

@JS('reportOpenFoodSmoke')
external void _report(JSString text);

Future<void> main() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    final loopback = Uri.parse('https://127.0.0.1:9');
    final client = await OpenFoodClient.create(
      providers: [
        const PantryProvider(responseDelay: Duration.zero),
        OpenFoodFactsProvider.forWeb(
          productBase: loopback,
          searchBase: loopback,
        ),
        UsdaProvider.proxyForWeb(baseUrl: loopback.replace(path: '/fdc/v1')),
      ],
    );
    final registry = {
      for (final provider in await client.providers) provider.id,
    };
    if (registry.length != 3 ||
        !registry.containsAll(['off', 'usda', PantryProvider.providerId])) {
      throw StateError(
        'Expected both installed provider modules and the Flutter fixture',
      );
    }
    final search = await client.search(
      'oats',
      options: QueryOptions(providers: [PantryProvider.providerId]),
    );
    if (search.items.isEmpty) {
      throw StateError('The Flutter fixture returned no foods');
    }
    for (final provider in ['off', 'usda']) {
      final lookup = await client.getById(
        'fixture.invalid',
        provider: provider,
      );
      if (lookup.providerResults.single.outcome.error?.code !=
          ErrorCode.invalidRequest) {
        throw StateError(
          'The installed $provider module did not execute a lookup',
        );
      }
    }
    final frame = Completer<void>();
    runApp(PantryApp(openClient: () async => client));
    WidgetsBinding.instance.addPostFrameCallback((_) => frame.complete());
    await frame.future;
    _report(
      'PASS standalone Flutter Web with installed OpenFood archives'.toJS,
    );
  } catch (error) {
    _report('FAIL standalone Flutter Web: $error'.toJS);
  }
}
