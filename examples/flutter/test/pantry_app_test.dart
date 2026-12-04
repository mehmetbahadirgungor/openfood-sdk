import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openfood/openfood.dart';
import 'package:openfood_flutter_example/main.dart';
import 'package:openfood_flutter_example/pantry_provider.dart';

void main() {
  final libraryPath = Platform.environment['OPENFOOD_DART_LIBRARY'];
  final skipNativeTests = libraryPath == null || libraryPath.isEmpty;

  testWidgets('describes startup failure without exposing library details', (
    tester,
  ) async {
    await tester.pumpWidget(
      PantryApp(
        openClient: () async => throw StateError('private loader details'),
      ),
    );
    await tester.pump();

    expect(find.text('Could not open the OpenFood library.'), findsOneWidget);
    expect(find.textContaining('private loader details'), findsNothing);
  });

  testWidgets('searches, pages, and distinguishes an empty ID lookup', (
    tester,
  ) async {
    final client = await _openClient(
      tester,
      libraryPath!,
      const PantryProvider(responseDelay: Duration.zero),
    );
    await _showApp(tester, client);

    await tester.tap(find.widgetWithText(FilledButton, 'Search'));
    await _waitForWidget(tester, find.text('Rolled oats'));
    expect(find.text('2 matches'), findsOneWidget);
    expect(find.text('pantry-fixture · 1 retrieved'), findsOneWidget);
    expect(find.textContaining('g protein per 100 g'), findsOneWidget);

    await tester.tap(find.text('Next page'));
    await _waitForWidget(tester, find.text('Steel-cut oats'));
    expect(find.text('Rolled oats'), findsNothing);
    expect(find.text('Next page'), findsNothing);

    await tester.tap(find.text('By record ID'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'PAN-003');
    await tester.tap(find.widgetWithText(FilledButton, 'Look up'));
    await _waitForWidget(tester, find.text('Chickpeas'));

    await tester.enterText(find.byType(TextField), 'missing');
    await tester.tap(find.widgetWithText(FilledButton, 'Look up'));
    await _waitForWidget(tester, find.text('No matching foods.'));
    expect(find.text('pantry-fixture · 0 retrieved'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _waitForClose(tester, client);
  }, skip: skipNativeTests);

  testWidgets('cancels a running provider request and keeps the client open', (
    tester,
  ) async {
    final provider = _BlockingPantry();
    final client = await _openClient(tester, libraryPath!, provider);
    await _showApp(tester, client);

    await tester.tap(find.widgetWithText(FilledButton, 'Search'));
    await _waitFor(tester, () => provider.started);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await _waitForWidget(tester, find.text('Request cancelled.'));
    await _waitFor(tester, () => provider.stopped);
    expect(find.text('Cancel'), findsNothing);
    expect(
      await tester.runAsync(() => client.lifecycle),
      ClientLifecycle.active,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await _waitForClose(tester, client);
  }, skip: skipNativeTests);
}

Future<OpenFoodClient> _openClient(
  WidgetTester tester,
  String libraryPath,
  FoodProvider provider,
) async {
  final client = (await tester.runAsync(
    () => OpenFoodClient.create(
      nativeLibraryPath: libraryPath,
      providers: [provider],
    ),
  ))!;
  addTearDown(client.close);
  return client;
}

Future<void> _showApp(WidgetTester tester, OpenFoodClient client) async {
  await tester.pumpWidget(PantryApp(openClient: () async => client));
  await tester.pump();
  expect(find.text('OpenFood Pantry'), findsOneWidget);
}

Future<void> _waitForWidget(WidgetTester tester, Finder finder) async {
  await _waitFor(tester, () => finder.evaluate().isNotEmpty);
  expect(finder, findsOneWidget);
}

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  final elapsed = Stopwatch()..start();
  while (!condition() && elapsed.elapsed < const Duration(seconds: 5)) {
    // Let the native bridge and its Dart callbacks run outside fake widget time.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue);
}

Future<void> _waitForClose(WidgetTester tester, OpenFoodClient client) async {
  final lifecycle = await tester.runAsync(() async {
    final elapsed = Stopwatch()..start();
    while (elapsed.elapsed < const Duration(seconds: 5)) {
      if (await client.lifecycle == ClientLifecycle.closed) {
        return ClientLifecycle.closed;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return client.lifecycle;
  });
  expect(lifecycle, ClientLifecycle.closed);
}

final class _BlockingPantry extends FoodProvider {
  bool started = false;
  bool stopped = false;

  @override
  String get id => PantryProvider.providerId;

  @override
  ProviderCapabilities get capabilities =>
      const ProviderCapabilities(textSearch: true);

  @override
  Future<ProviderSearchPage> search(
    ProviderSearchRequest request,
    ProviderRequestOptions options,
  ) async {
    started = true;
    await options.cancellation.whenCancelled;
    stopped = true;
    throw const SdkError(ErrorCode.cancelled);
  }
}
