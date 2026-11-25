import 'dart:async';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart'
    show ExternalLibrary;
import 'package:poc_native_off/poc_native_off.dart' as nativeOff;
import 'package:poc_native_usda/poc_native_usda.dart' as nativeUsda;
import 'package:poc_off/poc_off.dart' as off;
import 'package:poc_usda/poc_usda.dart' as usda;

import 'src/rust/api/poc_registry.dart';
import 'src/rust/api/simple.dart';
import 'src/rust/frb_generated.dart';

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
  final corePath = Platform.environment['OPENFOOD_RUST_LIB'];
  check(corePath != null && corePath.isNotEmpty,
      'Set OPENFOOD_RUST_LIB to the built core library.');

  await RustLib.init(externalLibrary: ExternalLibrary.open(corePath!));
  try {
    final registry = await pocRegistryCreate();
    final isolatedRegistry = await pocRegistryCreate();
    check(await pocEcho(query: 'apple') == 'rust:apple', 'POC-001 failed');

    var callbackCount = 0;
    final roundtrip = await pocRoundtrip(
      query: 'apple',
      callback: (query) async {
        callbackCount++;
        await Future<void>.delayed(const Duration(milliseconds: 25));
        return 'dart-provider:$query';
      },
    ).timeout(const Duration(seconds: 10));
    check(roundtrip == 'rust:dart-provider:apple' && callbackCount == 1,
        'POC-002/003 failed: $roundtrip ($callbackCount callbacks)');

    check(await pocPackageRegister(registry: registry, id: 'off', callback: off.search),
        'Dart OFF package registration failed');
    check(await pocPackageRegister(registry: registry, id: 'usda', callback: usda.search),
        'Dart USDA package registration failed');
    check(!await pocPackageRegister(registry: registry, id: 'off', callback: usda.search),
        'Duplicate registration was accepted');
    check(await pocPackageRegister(
        registry: isolatedRegistry, id: 'off', callback: usda.search),
        'An independent SDK instance could not register the same provider id');
    check((await pocPackageSearch(registry: isolatedRegistry, query: 'instance-b'))
            .join('|') == 'usda:instance-b',
        'Independent registry did not retain its own provider');

    for (final query in ['apple', 'süt', '']) {
      final values = await pocPackageSearch(registry: registry, query: query)
          .timeout(const Duration(seconds: 10));
      check(values.join('|') == 'off:$query|usda:$query',
          'POC-004A returned $values for $query');
    }
    final parallel = List.generate(32, (index) => 'parallel-$index');
    final responses = await Future.wait(parallel.map(
        (query) => pocPackageSearch(registry: registry, query: query)))
        .timeout(const Duration(seconds: 10));
    for (var index = 0; index < parallel.length; index++) {
      final query = parallel[index];
      check(responses[index].toSet().containsAll(['off:$query', 'usda:$query']) &&
          responses[index].length == 2, 'Concurrent provider response mismatch for $query');
    }
    print('PASS native FRB 32 overlapping searches');

    check(await pocPackageRemove(registry: registry, id: 'off'), 'Dart OFF removal failed');
    check(!await pocPackageRemove(registry: registry, id: 'off'), 'Missing removal returned true');
    check((await pocPackageSearch(registry: registry, query: 'rice')).join('|') == 'usda:rice',
        'Dart provider removal left it registered');
    check(await pocPackageRemove(registry: registry, id: 'usda'), 'Dart USDA removal failed');
    check((await pocPackageSearch(registry: registry, query: 'rice')).isEmpty,
        'Dart provider registry was not empty');
    check(await pocPackageRemove(registry: isolatedRegistry, id: 'off'),
        'Independent registry cleanup failed');
    check((await pocPackageSearch(registry: isolatedRegistry, query: 'rice')).isEmpty,
        'Independent registry did not clean up');
    print('PASS POC-001/002/003/004A: Dart/Rust, packages, and per-instance isolation');

    check(await pocPackageRegister(registry: registry, id: 'native-off', callback: nativeOff.search),
        'Native OFF package registration failed');
    check(
        await pocPackageRegister(registry: registry, id: 'native-usda', callback: nativeUsda.search),
        'Native USDA package registration failed');
    for (final query in ['apple', 'süt', '']) {
      final values = await pocPackageSearch(registry: registry, query: query)
          .timeout(const Duration(seconds: 10));
      check(values.join('|') == 'off:$query|usda:$query',
          'POC-004B returned $values for $query');
    }
    check(await pocPackageRemove(registry: registry, id: 'native-off'), 'Native OFF removal failed');
    check(await pocPackageRemove(registry: registry, id: 'native-usda'),
        'Native USDA removal failed');
    check((await pocPackageSearch(registry: registry, query: 'rice')).isEmpty,
        'Native provider registry was not empty');
    print('PASS POC-004B: independently compiled Rust provider libraries');

    final entered = Completer<void>();
    final release = Completer<String>();
    check(
        await pocPackageRegister(
          registry: registry,
          id: 'slow',
          callback: (query) {
            if (!entered.isCompleted) entered.complete();
            return release.future;
          },
        ),
        'Slow provider registration failed');
    final releasedBefore = await pocRegistryReleased(registry: registry);
    final inFlight = pocPackageSearch(registry: registry, query: 'slow')
        .timeout(const Duration(seconds: 10));
    await entered.future.timeout(const Duration(seconds: 10));
    check(await pocPackageRemove(registry: registry, id: 'slow'), 'In-flight removal failed');
    check((await pocPackageSearch(registry: registry, query: 'after-remove')).isEmpty,
        'A new query targeted the removed provider');
    check(await pocRegistryReleased(registry: registry) == releasedBefore,
        'Rust dropped the callback while its search was in flight');
    release.complete('slow:completed');
    check((await inFlight).join() == 'slow:completed',
        'Removal invalidated a callback already in flight');
    check(await pocRegistryReleased(registry: registry) == releasedBefore + 1,
        'Rust retained the removed callback after its final search completed');
    print('PASS FRB released the removed callback after its in-flight search');
    print('PASS POC-005: removal excludes new calls and retains in-flight callback');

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

    final providerValue = await pocProviderCall(
      query: 'soup',
      callback: (query) => safeProviderCall(off.search, query),
    ).timeout(const Duration(seconds: 10));
    check(providerValue == 'off:soup',
        'Successful provider response was not decoded: $providerValue');

    Object? providerError;
    try {
      await pocProviderCall(
        query: 'error',
        callback: (query) => safeProviderCall(
          (_) async => throw StateError('poc-provider-error'),
          query,
        ),
      ).timeout(
        const Duration(seconds: 10),
      );
    } catch (error) {
      providerError = error;
    }
    check(providerError?.toString().contains('poc-provider-error') ?? false,
        'Provider error did not cross Rust/Dart boundary: $providerError');
    print('PASS POC-006: callback errors are enveloped and returned as Rust errors');

    if (Platform.environment['POC_NO_RUST_TOOLCHAIN'] == '1') {
      print('PASS POC-007-runtime: prebuilt native artifacts run without Rust tooling');
    }
  } finally {
    RustLib.dispose();
  }
}
