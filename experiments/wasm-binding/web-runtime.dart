import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:poc_off/poc_off.dart' as off;
import 'package:poc_usda/poc_usda.dart' as usda;

import 'package:openfood_poc_web/openfood_poc_web.dart';

@JS('openfoodLifetimeEnabled')
external JSBoolean? get lifetimeEnabled;

@JS('openfoodLifetimeToken')
external JSObject lifetimeToken();

@JS('openfoodLifetimeRead')
external JSString readLifetimeToken(JSObject token);

@JS('openfoodLifetimeReleased')
external JSPromise<JSBoolean> lifetimeReleased();

Future<void> registerTracked(PocRegistry registry) async {
  final token = lifetimeToken();
  check(await pocPackageRegister(
    registry: registry,
    id: 'tracked',
    callback: (query) async => '${readLifetimeToken(token).toDart}:$query',
  ), 'Tracked registration failed');
}

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<String> safeProviderCall(
  Future<String> Function(String) provider,
  String query,
) async {
  try {
    return 'ok:${await provider(query)}';
  } catch (error) {
    return 'error:$error';
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String result;
  try {
    await initializeOpenFood();
    check(await pocEcho(query: 'apple') == 'rust:apple', 'POC-001 failed');

    final packagedClient = await OpenFoodWebClient.create();
    check(await packagedClient.register('off', off.search), 'Web SDK registration failed');
    check((await packagedClient.search('apple')).single == 'off:apple', 'Web SDK search failed');
    check(await packagedClient.remove('off'), 'Web SDK removal failed');

    var callbackCount = 0;
    final callbackResult = await pocRoundtrip(
      query: 'apple',
      callback: (query) async {
        callbackCount++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return 'web-provider:$query';
      },
    ).timeout(const Duration(seconds: 10));
    check(callbackResult == 'rust:web-provider:apple' && callbackCount == 1,
        'POC-002/003 failed: $callbackResult ($callbackCount callbacks)');

    final registry = await pocRegistryCreate();
    final isolatedRegistry = await pocRegistryCreate();
    check(await pocPackageRegister(registry: registry, id: 'off', callback: off.search),
        'OFF registration failed');
    check(await pocPackageRegister(
        registry: isolatedRegistry, id: 'off', callback: off.search),
        'Independent registry registration failed');
    for (final query in ['apple', 'süt', '']) {
      final values = await pocPackageSearch(registry: registry, query: query)
          .timeout(const Duration(seconds: 10));
      check(values.join('|') == 'off:$query', 'Provider result mismatch: $values');
    }
    check(await pocPackageRemove(registry: registry, id: 'off'),
        'Provider removal failed');
    check((await pocPackageSearch(registry: registry, query: 'rice')).isEmpty,
        'Removed provider received a new query');
    check((await pocPackageSearch(registry: isolatedRegistry, query: 'pear'))
            .join('|') == 'off:pear',
        'Registry instances were not isolated');
    check(await pocPackageRemove(registry: isolatedRegistry, id: 'off'),
        'Independent provider removal failed');

    check(await pocPackageRegister(registry: registry, id: 'off', callback: off.search),
        'OFF package re-registration failed');
    check(await pocPackageRegister(registry: registry, id: 'usda', callback: usda.search),
        'USDA package registration failed');
    final queries = List.generate(32, (index) => 'query-$index');
    final results = await Future.wait(queries.map(
        (query) => pocPackageSearch(registry: registry, query: query)))
        .timeout(const Duration(seconds: 10));
    for (var index = 0; index < queries.length; index++) {
      final query = queries[index];
      check(results[index].toSet().containsAll(['off:$query', 'usda:$query']) &&
          results[index].length == 2, 'Concurrent provider response mismatch for $query');
    }
    check(await pocPackageRemove(registry: registry, id: 'off'), 'OFF cleanup failed');
    check(await pocPackageRemove(registry: registry, id: 'usda'), 'USDA cleanup failed');
    print('PASS FRB two provider packages and 32 overlapping searches');

    final entered = Completer<void>();
    final release = Completer<String>();
    check(await pocPackageRegister(
        registry: registry,
        id: 'slow',
        callback: (_) {
          if (!entered.isCompleted) entered.complete();
          return release.future;
        }), 'Slow provider registration failed');
    final releasedBefore = await pocRegistryReleased(registry: registry);
    final inFlight = pocPackageSearch(registry: registry, query: 'slow')
        .timeout(const Duration(seconds: 10));
    await entered.future.timeout(const Duration(seconds: 10));
    check(await pocPackageRemove(registry: registry, id: 'slow'),
        'In-flight provider removal failed');
    check((await pocPackageSearch(registry: registry, query: 'after-remove')).isEmpty,
        'Removed provider received a new operation');
    check(await pocRegistryReleased(registry: registry) == releasedBefore,
        'Rust dropped the callback while its search was in flight');
    release.complete('slow:completed');
    check((await inFlight).join() == 'slow:completed',
        'In-flight callback was not retained');
    check(await pocRegistryReleased(registry: registry) == releasedBefore + 1,
        'Rust retained the removed callback after its final search completed');
    print('PASS FRB released the removed callback after its in-flight search');

    if (lifetimeEnabled?.toDart ?? false) {
      await registerTracked(registry);
      check((await pocPackageSearch(registry: registry, query: 'apple')).single ==
          'tracked:apple', 'Tracked callback failed');
      check(await pocPackageRemove(registry: registry, id: 'tracked'),
          'Tracked removal failed');
      check((await lifetimeReleased().toDart).toDart,
          'Dart/JS callback state remained reachable after removal');
      print('PASS FRB browser removed callback state became collectible');
    }

    for (final reason in [PocErrorCode.cancelled, PocErrorCode.timedOut]) {
      final entered = Completer<void>();
      final stopped = Completer<PocErrorCode>();
      final cancellation = await pocCancellationCreate(callback: (reason) async => stopped.complete(reason));
      final pending = pocTypedCall(
        query: 'slow',
        callback: (_) async {
          entered.complete();
          return PocOutcome(error: await stopped.future);
        },
      );
      await entered.future.timeout(const Duration(seconds: 10));
      final abort = reason == PocErrorCode.timedOut
          ? Future<bool>.delayed(const Duration(milliseconds: 50),
              () => pocAbort(cancellation: cancellation, reason: reason))
          : pocAbort(cancellation: cancellation, reason: reason);
      check(await abort.timeout(const Duration(seconds: 10)), 'Abort was not dispatched');
      check((await pending.timeout(const Duration(seconds: 10))).error == reason,
          'Abort reason did not reach the pending provider');
      check(!await pocAbort(cancellation: cancellation, reason: reason), 'Abort dispatched twice');
    }
    print('PASS FRB cooperative cancellation and timeout');

    final typed = await pocTypedCall(
      query: 'error',
      callback: (_) async {
        try {
          throw StateError('foreign provider failed');
        } on StateError {
          return const PocOutcome(error: PocErrorCode.providerFailed);
        }
      },
    ).timeout(const Duration(seconds: 10));
    check(typed.error == PocErrorCode.providerFailed && typed.value == null,
        'Typed provider failure was not retained');
    print('PASS FRB typed provider error');

    final success = await pocProviderCall(
      query: 'soup',
      callback: (query) => safeProviderCall(off.search, query),
    ).timeout(const Duration(seconds: 10));
    check(success == 'off:soup', 'Successful callback result mismatch: $success');
    Object? providerError;
    try {
      await pocProviderCall(
        query: 'error',
        callback: (query) => safeProviderCall(
          (_) async => throw StateError('poc-web-provider-error'),
          query,
        ),
      ).timeout(const Duration(seconds: 10));
    } catch (error) {
      providerError = error;
    }
    check(providerError?.toString().contains('poc-web-provider-error') ?? false,
        'Callback error did not cross the Rust/Dart boundary: $providerError');

    result = 'PASS POC-001/002/003/004A/005/006: browser Flutter/WASM runtime';
  } catch (error, stack) {
    result = 'FAIL browser Flutter/WASM runtime: $error';
    debugPrintStack(stackTrace: stack);
  }
  debugPrint(result);
  runApp(Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: Text(result)),
  ));
}
