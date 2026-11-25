import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'sdk.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Map<String, dynamic> decodeFixture(String name) =>
    jsonDecode(File('experiments/architecture-comparison/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

Future<Map<String, dynamic>> getJson(String url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(Uri.parse(url))).close();
    return jsonDecode(await utf8.decoder.bind(response).join()) as Map<String, dynamic>;
  } finally {
    client.close(force: true);
  }
}

Future<void> main() async {
  final baseUrl = Platform.environment['BASE_URL'];
  check(baseUrl != null, 'BASE_URL is required');
  final expected = decodeFixture('expected-apple.json');
  final fixtureDirectory = 'experiments/architecture-comparison/fixtures';
  final processed = processDocuments(
    File('$fixtureDirectory/off-apple.json').readAsStringSync(),
    File('$fixtureDirectory/usda-apple.json').readAsStringSync(),
  );
  final expectedOffUsda = (expected['groups'] as List)
      .where((group) => (group as Map)['gtin'] != null)
      .toList();
  check(jsonEncode(processed) == jsonEncode(expectedOffUsda),
      'processing-only result differs from golden fixture');
  check(normalizeGtin('036000291452') == '00036000291452', 'valid GTIN was not normalized');
  check(normalizeGtin('036000291453') == null, 'invalid GTIN check digit was accepted');
  final orchardFoods = (jsonDecode(File('experiments/architecture-comparison/fixtures/custom-apple.json')
      .readAsStringSync()) as List).map((item) => Map<String, dynamic>.from(item as Map)).toList();
  final client = Client(baseUrl: baseUrl!, timeoutMs: 3000, cacheTtlMs: 30000);
  try {
    Future<List<Map<String, dynamic>>> orchard(String _, CancellationToken token) async {
      token.throwIfCancelled();
      await Future<void>.delayed(Duration.zero);
      return orchardFoods;
    }

    check(client.register('orchard', orchard), 'custom provider registration failed');
    check(!client.register('orchard', orchard), 'duplicate provider id was accepted');
    final first = await client.search('apple');
    check(jsonEncode(first['groups']) == jsonEncode(expected['groups']), 'normalized output differs from golden fixture');
    check(jsonEncode(first['providers']) == jsonEncode(expected['providers']), 'provider status differs from golden fixture');
    check(first['cacheHit'] == false, 'first result must be a cache miss');

    final countsBefore = await getJson('$baseUrl/__stats');
    final hit = await client.search(' apple ');
    final countsAfter = await getJson('$baseUrl/__stats');
    check(hit['cacheHit'] == true, 'equivalent query did not hit cache');
    check(jsonEncode(countsBefore) == jsonEncode(countsAfter), 'cache hit issued HTTP requests');
    client.clearCache();
    check((await client.search('apple'))['cacheHit'] == false, 'clearCache did not invalidate cache');

    final other = Client(baseUrl: baseUrl, cacheTtlMs: 0);
    check(other.register('orchard', orchard), 'provider registry leaked across clients');
    check(other.remove('orchard'), 'provider removal failed');
    check(!other.remove('orchard'), 'removing a missing provider returned true');
    other.close();

    final entered = Completer<void>();
    final release = Completer<void>();
    check(client.register('pending', (query, token) async {
      entered.complete();
      await release.future;
      return [
        {'providerId': 'pending', 'externalId': 'old', 'gtin': null, 'name': 'Pending', 'brands': <String>[], 'nutrients': <String, dynamic>{}},
      ];
    }), 'pending provider registration failed');
    final pending = client.search('inflight', providerIds: ['pending']);
    await entered.future;
    check(client.remove('pending'), 'in-flight provider removal failed');
    final removed = await client.search('after-remove', providerIds: ['pending']);
    check((removed['groups'] as List).isEmpty && (removed['providers'] as List).isEmpty,
        'new query targeted a removed provider');
    release.complete();
    final completed = await pending;
    check(completed['groups'][0]['foods'][0]['name'] == 'Pending', 'removal cancelled an in-flight provider');

    check(client.register('timed', (query, token) async {
      await token.whenCancelled;
      token.throwIfCancelled();
      return <Map<String, dynamic>>[];
    }), 'timeout provider registration failed');
    final timeout = await client.search('timeout-custom', providerIds: ['timed'], timeoutMs: 20);
    check(timeout['providers'][0]['error']['code'] == 'timeout', 'timeout was not a typed provider error');
    final httpTimeout = await client.search('timeout', providerIds: ['off'], timeoutMs: 20, useCache: false);
    check(httpTimeout['providers'][0]['error']['code'] == 'timeout', 'HTTP timeout was not a typed provider error');
    client.remove('timed');

    check(client.register('broken', (query, token) async => throw StateError('custom provider exploded')),
        'error provider registration failed');
    final broken = await client.search('error-custom', providerIds: ['broken']);
    check(broken['providers'][0]['error']['code'] == 'provider', 'custom exception was not typed');
    client.remove('broken');

    final cancelToken = CancellationToken();
    final cancelEntered = Completer<void>();
    final cancelStopped = Completer<void>();
    check(client.register('cancel', (query, token) async {
      cancelEntered.complete();
      try {
        await token.whenCancelled;
        token.throwIfCancelled();
        return <Map<String, dynamic>>[];
      } finally {
        cancelStopped.complete();
      }
    }), 'cancellation provider registration failed');
    final cancelled = client.search('cancel', providerIds: ['cancel'], timeoutMs: 3000, cancellation: cancelToken);
    await cancelEntered.future;
    cancelToken.cancel();
    try {
      await cancelled;
      throw StateError('cancelled search returned a result');
    } on OperationCancelled {
      // Expected API cancellation result.
    }
    await cancelStopped.future;

    final partial = await client.search('unavailable', providerIds: ['off', 'usda'], useCache: false);
    final partialStatus = {for (final item in partial['providers']) item['providerId']: item};
    check(partialStatus['off']['error']['code'] == 'http', 'HTTP failure was not typed');
    check(partialStatus['usda']['status'] == 'success', 'successful provider was lost after a sibling error');
    final malformed = await client.search('malformed', providerIds: ['off'], useCache: false);
    check(malformed['providers'][0]['error']['code'] == 'parse', 'malformed JSON was not typed');

    final concurrent = await Future.wait(List.generate(8, (index) =>
        client.search('parallel-$index', providerIds: ['off', 'usda'], useCache: false)));
    check(concurrent.every((item) => item['groups'].length == 1 && item['groups'][0]['foods'].length == 2),
        'concurrent query output differed');
  } finally {
    client.close();
  }
  print('PASS Architecture B Dart contract');
}
