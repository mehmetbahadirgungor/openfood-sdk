import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart'
    show ExternalLibrary;

import 'src/rust/api/comparison.dart';
import 'src/rust/frb_generated.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

bool deepEquals(Object? left, Object? right) {
  if (left is num && right is num) return left == right;
  if (left is List && right is List) {
    return left.length == right.length &&
        List.generate(
          left.length,
          (index) => deepEquals(left[index], right[index]),
        ).every((value) => value);
  }
  if (left is Map && right is Map) {
    if (left.length != right.length ||
        !left.keys.toSet().containsAll(right.keys))
      return false;
    return left.keys.every((key) => deepEquals(left[key], right[key]));
  }
  return left == right;
}

Map<String, dynamic> readFixture(String file) => jsonDecode(
  File('${Platform.environment['FIXTURES_DIR']}/$file').readAsStringSync(),
) as Map<String, dynamic>;

Future<Map<String, dynamic>> stats(String baseUrl) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(Uri.parse('$baseUrl/__stats')))
        .close();
    return jsonDecode(await utf8.decoder.bind(response).join())
        as Map<String, dynamic>;
  } finally {
    client.close(force: true);
  }
}

Future<void> main() async {
  await RustLib.init(
    externalLibrary: ExternalLibrary.open(
      Platform.environment['OPENFOOD_RUST_LIB']!,
    ),
  );
  final baseUrl = Platform.environment['BASE_URL']!;
  final expected = readFixture('expected-apple.json');
  final fixtureDirectory = Platform.environment['FIXTURES_DIR']!;
  final processed = jsonDecode(
    processDocuments(
      offJson: File('$fixtureDirectory/off-apple.json').readAsStringSync(),
      usdaJson: File('$fixtureDirectory/usda-apple.json').readAsStringSync(),
    ),
  );
  final expectedOffUsda = (expected['groups'] as List)
      .where((group) => (group as Map)['gtin'] != null)
      .toList();
  check(
    deepEquals(processed, expectedOffUsda),
    'processing-only result differs from golden fixture',
  );
  final orchardFoods = jsonDecode(
    File('${Platform.environment['FIXTURES_DIR']}/custom-apple.json')
        .readAsStringSync(),
  );
  check(
    normalizeGtin(value: '036000291452') == '00036000291452',
    'valid GTIN was not normalized',
  );
  check(
    normalizeGtin(value: '036000291453') == null,
    'invalid GTIN check digit was accepted',
  );

  final client = await clientNew(
    baseUrl: baseUrl,
    timeoutMs: 3000,
    cacheTtlMs: 30000,
    cacheCapacity: 128,
  );
  check(
    await clientRegister(
      client: client,
      id: 'orchard',
      callback: (query, cancellation) async => jsonEncode(orchardFoods),
    ),
    'custom provider registration failed',
  );
  check(
    !await clientRegister(
      client: client,
      id: 'orchard',
      callback: (query, cancellation) async => jsonEncode(orchardFoods),
    ),
    'duplicate provider id was accepted',
  );

  Map<String, dynamic> decodeResult(String value) =>
      jsonDecode(value) as Map<String, dynamic>;
  final first = decodeResult(
    await clientSearch(
      client: client,
      query: 'apple',
      providerIds: null,
      useCache: true,
      timeoutMs: 3000,
      cancellation: cancellationNew(),
    ),
  );
  check(
    deepEquals(first['groups'], expected['groups']),
    'normalized output differs from golden fixture',
  );
  check(
    deepEquals(first['providers'], expected['providers']),
    'provider status differs from golden fixture',
  );
  check(first['cacheHit'] == false, 'first result must be a cache miss');

  final before = await stats(baseUrl);
  final hit = decodeResult(
    await clientSearch(
      client: client,
      query: ' apple ',
      providerIds: null,
      useCache: true,
      timeoutMs: 3000,
      cancellation: cancellationNew(),
    ),
  );
  final after = await stats(baseUrl);
  check(hit['cacheHit'] == true, 'equivalent query did not hit cache');
  check(deepEquals(before, after), 'cache hit issued HTTP requests');
  clientClearCache(client: client);
  final cleared = decodeResult(
    await clientSearch(
      client: client,
      query: 'apple',
      providerIds: null,
      useCache: true,
      timeoutMs: 3000,
      cancellation: cancellationNew(),
    ),
  );
  check(cleared['cacheHit'] == false, 'clearCache did not invalidate cache');

  final other = await clientNew(
    baseUrl: baseUrl,
    timeoutMs: 1000,
    cacheTtlMs: 0,
    cacheCapacity: 128,
  );
  check(
    await clientRegister(
      client: other,
      id: 'orchard',
      callback: (query, token) async => jsonEncode(orchardFoods),
    ),
    'provider registry leaked across clients',
  );
  check(
    await clientRemove(client: other, id: 'orchard'),
    'provider removal failed',
  );
  check(
    !await clientRemove(client: other, id: 'orchard'),
    'removing a missing provider returned true',
  );

  check(
    await clientRegister(
      client: client,
      id: 'timed',
      callback: (query, token) async {
        await cancellationWait(token: token);
        return '[]';
      },
    ),
    'timeout provider registration failed',
  );
  final timeout = decodeResult(
    await clientSearch(
      client: client,
      query: 'timeout-custom',
      providerIds: ['timed'],
      useCache: false,
      timeoutMs: 20,
      cancellation: cancellationNew(),
    ),
  );
  check(
    timeout['providers'][0]['error']['code'] == 'timeout',
    'custom timeout was not typed',
  );
  final httpTimeout = decodeResult(
    await clientSearch(
      client: client,
      query: 'timeout',
      providerIds: ['off'],
      useCache: false,
      timeoutMs: 20,
      cancellation: cancellationNew(),
    ),
  );
  check(
    httpTimeout['providers'][0]['error']['code'] == 'timeout',
    'HTTP timeout was not typed',
  );
  check(
    await clientRemove(client: client, id: 'timed'),
    'timeout provider cleanup failed',
  );

  check(
    await clientRegister(
      client: client,
      id: 'malformed-custom',
      callback: (query, token) async => '{',
    ),
    'malformed custom provider registration failed',
  );
  final malformedCustom = decodeResult(
    await clientSearch(
      client: client,
      query: 'malformed-custom',
      providerIds: ['malformed-custom'],
      useCache: false,
      timeoutMs: 1000,
      cancellation: cancellationNew(),
    ),
  );
  check(
    malformedCustom['providers'][0]['error']['code'] == 'parse',
    'custom parse error was not typed',
  );
  check(
    await clientRemove(client: client, id: 'malformed-custom'),
    'custom parse provider cleanup failed',
  );

  final cancelEntered = Completer<void>();
  final cancelStopped = Completer<void>();
  check(
    await clientRegister(
      client: client,
      id: 'cancel',
      callback: (query, token) async {
        cancelEntered.complete();
        await cancellationWait(token: token);
        cancelStopped.complete();
        return '[]';
      },
    ),
    'cancellation provider registration failed',
  );
  final cancelToken = cancellationNew();
  final cancelled = clientSearch(
    client: client,
    query: 'cancel',
    providerIds: ['cancel'],
    useCache: false,
    timeoutMs: 3000,
    cancellation: cancelToken,
  );
  await cancelEntered.future.timeout(const Duration(seconds: 5));
  cancellationCancel(token: cancelToken);
  var cancelledWithTypedError = false;
  try {
    await cancelled;
  } catch (error) {
    cancelledWithTypedError = error.toString().contains('cancelled');
  }
  check(
    cancelledWithTypedError,
    'cancel did not return a typed cancellation error',
  );
  await cancelStopped.future.timeout(const Duration(seconds: 5));
  check(
    cancellationIsCancelled(token: cancelToken),
    'cancellation token did not retain state',
  );
  check(
    await clientRemove(client: client, id: 'cancel'),
    'cancel provider cleanup failed',
  );

  final partial = decodeResult(
    await clientSearch(
      client: client,
      query: 'unavailable',
      providerIds: ['off', 'usda'],
      useCache: false,
      timeoutMs: 1000,
      cancellation: cancellationNew(),
    ),
  );
  final partialStatus = {
    for (final item in partial['providers']) item['providerId']: item,
  };
  check(
    partialStatus['off']['error']['code'] == 'http',
    'HTTP error was not typed',
  );
  check(
    partialStatus['usda']['status'] == 'success',
    'successful provider was lost after sibling failure',
  );
  final malformed = decodeResult(
    await clientSearch(
      client: client,
      query: 'malformed',
      providerIds: ['off'],
      useCache: false,
      timeoutMs: 1000,
      cancellation: cancellationNew(),
    ),
  );
  check(
    malformed['providers'][0]['error']['code'] == 'parse',
    'malformed JSON error was not typed',
  );

  final concurrent = await Future.wait(
    List.generate(
      8,
      (index) => clientSearch(
        client: client,
        query: 'parallel-$index',
        providerIds: ['off', 'usda'],
        useCache: false,
        timeoutMs: 3000,
        cancellation: cancellationNew(),
      ).then(decodeResult),
    ),
  );
  check(
    concurrent.every(
      (item) =>
          item['groups'].length == 1 && item['groups'][0]['foods'].length == 2,
    ),
    'concurrent query output differed',
  );

  RustLib.dispose();
  print('PASS Architecture A Dart contract');
}
