import 'dart:async';
import 'dart:js_interop';

import 'package:openfood/openfood.dart';

@JS('reportOpenFoodSmoke')
external void _report(JSString text);

final _total = BigInt.parse('18446744073709551615');

final class _Pantry extends FoodProvider {
  _Pantry(this.id);

  @override
  final String id;
  final waiting = Completer<ProviderRequestOptions>();

  @override
  ProviderCapabilities get capabilities =>
      const ProviderCapabilities(textSearch: true, pagination: true);

  @override
  Future<ProviderSearchPage> search(
    ProviderSearchRequest request,
    ProviderRequestOptions options,
  ) async {
    if (request.query == 'cancel') {
      waiting.complete(options);
      await options.cancellation.whenCancelled;
      throw const SdkError(ErrorCode.cancelled);
    }
    await Future<void>.delayed(Duration.zero);
    final externalId = request.cursor ?? '001';
    return ProviderSearchPage(
      foods: [
        Food(
          identity: FoodIdentity(providerId: id, externalId: externalId),
          name: 'Oats $externalId',
          provenance: Provenance(retrievedAt: DateTime.utc(2026)),
        ),
      ],
      totalCount: _total,
      nextCursor: request.cursor == null ? '002' : null,
    );
  }
}

void _check(bool condition, String caseName) {
  if (!condition) throw StateError(caseName);
}

Future<void> main() async {
  try {
    final provider = _Pantry('pantry');
    final client = await OpenFoodClient.create(providers: [provider]);
    var rankings = 0;
    final independent = await OpenFoodClient.create(
      providers: [_Pantry('other')],
      config: ClientConfig(
        ranker: (request) async {
          rankings++;
          return [BigInt.parse('9223372036854775807')];
        },
      ),
    );
    final pages = await Future.wait(
      List.generate(
        8,
        (index) => client.search(
          'oats $index',
          options: QueryOptions(deduplicate: false),
        ),
      ),
    );
    for (final first in pages) {
      _check(first.totalCount == _total, 'exact u64 count');
      _check(first.items.single.primary.name == 'Oats 001', 'first page');
      final next = (await first.nextPage())!;
      _check(next.items.single.primary.name == 'Oats 002', 'continuation');
      _check(await next.nextPage() == null, 'terminal page');
    }
    final token = client.cancellationToken();
    final pending = client
        .search('cancel', cancellation: token)
        .then<ErrorCode?>(
          (_) => null,
          onError: (Object error) => (error as SdkError).code,
        );
    final options = await provider.waiting.future;
    token.cancel();
    _check(await pending == ErrorCode.cancelled, 'Rust query cancellation');
    await options.cancellation.whenCancelled;
    _check(options.cancellation.isCancelled, 'Dart callback cancellation');
    await client.removeProvider('pantry');
    _check((await client.providers).isEmpty, 'provider removal');
    await client.close();
    _check(
      await client.lifecycle == ClientLifecycle.closed,
      'closed lifecycle',
    );
    final isolated = await independent.search(
      'oats',
      options: QueryOptions(ranking: RankingStrategy.custom),
    );
    _check(
      isolated.items.single.primary.identity.providerId == 'other',
      'instance isolation',
    );
    _check(rankings == 1, 'async Dart ranking');
    await independent.close();
    _report('PASS OpenFood Dart browser bridge'.toJS);
  } catch (error) {
    _report('FAIL OpenFood Dart browser bridge: $error'.toJS);
  }
}
