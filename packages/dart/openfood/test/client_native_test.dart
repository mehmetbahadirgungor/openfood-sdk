@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:openfood/openfood.dart';
import 'package:test/test.dart';

const _barcode = '036000291452';
final _maxCount = BigInt.parse('18446744073709551615');

final class _Pantry extends FoodProvider {
  _Pantry(this.id, {this.failure, this.delay, this.allowCaching = false});

  @override
  final String id;
  final Object? failure;
  final Future<void> Function(ProviderRequestOptions)? delay;
  final bool allowCaching;
  final requests = <ProviderSearchRequest>[];
  final settings = <ProviderRequestOptions>[];

  @override
  ProviderCapabilities get capabilities => ProviderCapabilities(
    textSearch: true,
    barcodeLookup: true,
    idLookup: true,
    batchLookup: true,
    pagination: true,
    filters: const FilterCapabilities(brand: true),
    localization: const LocalizationCapabilities(language: true, country: true),
    restrictions: ProviderRestrictions(allowCaching: allowCaching),
  );

  Food food(String externalId) => Food(
    identity: FoodIdentity(
      providerId: id,
      externalId: externalId,
      gtin: Gtin(_barcode),
    ),
    name: 'Oats $externalId',
    provenance: Provenance(retrievedAt: DateTime.utc(2026)),
    nutrition: Nutrition([
      NutritionSet(
        amount: 100,
        unit: Unit.gram,
        basis: NutritionBasis.standardAmount,
        nutrients: {
          Nutrient.protein.id: NutrientAmount(
            value: 10,
            unit: Unit.gram,
            source: NutritionSource(index: _maxCount),
          ),
        },
      ),
    ]),
  );

  @override
  Future<ProviderSearchPage> search(
    ProviderSearchRequest request,
    ProviderRequestOptions options,
  ) async {
    requests.add(request);
    settings.add(options);
    await delay?.call(options);
    if (failure case final error?) throw error;
    return ProviderSearchPage(
      foods: [food(request.cursor ?? '001')],
      totalCount: _maxCount,
      nextCursor: request.cursor == null ? '002' : null,
    );
  }

  @override
  Future<ProviderBarcodeResult> getByBarcode(
    Gtin barcode,
    ProviderRequestOptions options,
  ) async => ProviderBarcodeResult(
    foods: barcode == Gtin(_barcode) ? [food('001')] : [],
  );

  @override
  Future<Food?> getById(
    String externalId,
    ProviderRequestOptions options,
  ) async => externalId == 'missing' ? null : food(externalId);

  @override
  Future<List<BatchItem>> getBatch(
    List<String> externalIds,
    ProviderRequestOptions options,
  ) async => [
    for (final id in externalIds)
      BatchItem(
        externalId: id,
        outcome: switch (id) {
          'missing' => const BatchItemOutcome.notFound(),
          'bad' => const BatchItemOutcome.failed(
            error: SdkError(ErrorCode.parse),
          ),
          _ => BatchItemOutcome.found(food: food(id)),
        },
      ),
  ];
}

Matcher _sdkError(ErrorCode code) =>
    isA<SdkError>().having((error) => error.code, 'code', code);

void main() {
  final library = Platform.environment['OPENFOOD_DART_LIBRARY'];
  if (library == null || library.isEmpty) {
    test('Native bridge is configured', () {
      fail(
        'Set OPENFOOD_DART_LIBRARY to the absolute path of the compiled Dart bridge.',
      );
    });
    return;
  }

  Future<OpenFoodClient> client([
    List<FoodProvider> providers = const [],
  ]) async {
    final client = await OpenFoodClient.create(
      nativeLibraryPath: library,
      config: const ClientConfig(
        cacheEnabled: false,
        resilience: ResilienceConfig(maxRetries: 0),
      ),
      providers: providers,
    );
    addTearDown(client.close);
    return client;
  }

  test(
    'routes typed search and lookups and retains the provider cursor',
    () async {
      final pantry = _Pantry('pantry');
      final sdk = await client([pantry]);
      expect(await sdk.lifecycle, ClientLifecycle.active);
      final first = await sdk.search(
        'oats',
        options: QueryOptions(
          pageSize: 1,
          deduplicate: false,
          profile: DataProfile.nutrition,
          language: 'en',
          country: 'US',
          filters: const SearchFilters(brand: 'Mill'),
        ),
      );
      expect(first.items.single.primary.identity.externalId, '001');
      expect(first.totalCount, _maxCount);
      expect(first.providerResults.single.outcome.totalCount, _maxCount);
      expect(
        first
            .items
            .single
            .primary
            .nutrition
            ?.sets
            .single
            .protein
            ?.source
            ?.index,
        _maxCount,
      );
      expect(first.hasNextPage, isTrue);
      expect(first.isPartial, isFalse);
      expect(pantry.requests.single.pageSize, 1);
      expect(pantry.requests.single.filters?.brand, 'Mill');
      expect(pantry.settings.single.language, 'en');
      expect(pantry.settings.single.country, 'US');
      expect(pantry.settings.single.fields, contains(FoodField.nutrition));
      await pantry.settings.single.cancellation.whenCancelled;

      final next = (await first.nextPage())!;
      expect(next.items.single.primary.identity.externalId, '002');
      expect(await next.nextPage(), isNull);
      expect(pantry.requests.last.cursor, '002');
      final lookup = await sdk.getByBarcode(_barcode);
      expect(lookup.items.single.primary.gtin?.value, '00036000291452');
      expect((await sdk.getById('missing', provider: 'pantry')).items, isEmpty);
      expect(
        (await sdk.getById(
          '009',
          provider: 'pantry',
        )).items.single.primary.name,
        'Oats 009',
      );
      final batch = await sdk.getBatch([
        '009',
        'missing',
        'bad',
        '009',
      ], provider: 'pantry');
      expect(batch.items.map((item) => item.outcome.status), [
        BatchItemStatus.found,
        BatchItemStatus.notFound,
        BatchItemStatus.failed,
        BatchItemStatus.found,
      ]);
      expect(batch.isPartial, isTrue);
      expect(batch.items[2].outcome.error?.code, ErrorCode.parse);
    },
  );

  test(
    'preserves structured provider outcomes and sanitizes unexpected exceptions',
    () async {
      final sdk = await client([
        _Pantry('good'),
        _Pantry(
          'limited',
          failure: SdkError(
            ErrorCode.rateLimit,
            details: ErrorDetails(
              httpStatus: 429,
              retryAfterMillis: BigInt.from(12),
            ),
          ),
        ),
        _Pantry('unexpected', failure: StateError('fixture secret')),
      ]);
      final result = await sdk.search('oats');
      expect(result.items.single.primary.identity.providerId, 'good');
      expect(result.isPartial, isTrue);
      final errors = {
        for (final result in result.providerResults)
          result.providerId: result.outcome.error,
      };
      expect(errors['limited']?.code, ErrorCode.rateLimit);
      expect(errors['limited']?.details.httpStatus, 429);
      expect(errors['limited']?.details.retryAfterMillis, BigInt.from(12));
      expect(errors['unexpected']?.code, ErrorCode.parse);
      expect(
        errors['unexpected'].toString(),
        isNot(contains('fixture secret')),
      );
      await expectLater(
        sdk.search(' '),
        throwsA(_sdkError(ErrorCode.invalidRequest)),
      );
      await expectLater(
        sdk.getByBarcode('123'),
        throwsA(_sdkError(ErrorCode.invalidRequest)),
      );
    },
  );

  test(
    'retains a removed provider for in-flight work and isolates registries',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final sdk = await client([
        _Pantry(
          'pantry',
          delay: (_) async {
            entered.complete();
            await release.future;
          },
        ),
      ]);
      final other = await client([_Pantry('pantry')]);
      final pending = sdk.search('oats');
      await entered.future;
      await sdk.removeProvider('pantry');
      expect(await sdk.providers, isEmpty);
      expect(await other.getProvider('pantry'), isNotNull);
      release.complete();
      expect((await pending).items.single.primary.name, 'Oats 001');
      await sdk.close();
      await sdk.close();
      expect(await sdk.lifecycle, ClientLifecycle.closed);
      await expectLater(
        sdk.search('oats'),
        throwsA(_sdkError(ErrorCode.clientClosed)),
      );
      expect((await other.search('oats')).items, hasLength(1));
      await other.disableProvider('pantry');
      expect((await other.getProvider('pantry'))?.enabled, isFalse);
      await other.enableProvider('pantry');
      await other.setProviderPriority('pantry', 12);
      expect((await other.getProvider('pantry'))?.priority, 12);
    },
  );

  test(
    'propagates explicit cancellation and client shutdown to provider callbacks',
    () async {
      for (final close in [false, true]) {
        final entered = Completer<CancellationSignal>();
        final released = Completer<void>();
        final sdk = await client([
          _Pantry(
            'pantry',
            delay: (options) async {
              entered.complete(options.cancellation);
              await options.cancellation.whenCancelled;
              released.complete();
              throw const SdkError(ErrorCode.cancelled);
            },
          ),
        ]);
        final cancellation = sdk.cancellationToken();
        final pending = sdk.search('oats', cancellation: cancellation);
        final failed = expectLater(
          pending,
          throwsA(_sdkError(ErrorCode.cancelled)),
        );
        final signal = await entered.future;
        expect(signal.isCancelled, isFalse);
        if (close) {
          await sdk.close();
        } else {
          cancellation.cancel();
          expect(cancellation.isCancelled, isTrue);
        }
        await released.future;
        expect(signal.isCancelled, isTrue);
        await failed;
      }
    },
  );

  test(
    'uses Rust nutrition calculations and preserves missing values',
    () async {
      final sdk = await client();
      expect(await sdk.lifecycle, ClientLifecycle.created);
      expect(sdk.convertUnit(1.5, from: Unit.kilogram, to: Unit.gram), 1500);
      expect(
        () => sdk.convertUnit(1, from: Unit.gram, to: Unit.milliliter),
        throwsA(_sdkError(ErrorCode.unsupportedOperation)),
      );
      final nutrition = _Pantry('pantry').food('001').nutrition!;
      final result = sdk.calculateNutrition(nutrition, 50, Unit.gram);
      expect(result.protein?.value, 5);
      expect(result.fat, isNull);
    },
  );

  test(
    'custom ranking receives projected candidates and keeps exact scores',
    () async {
      final requests = <RankingRequest>[];
      final sdk = await OpenFoodClient.create(
        nativeLibraryPath: library,
        providers: [_Pantry('alpha'), _Pantry('beta')],
        config: ClientConfig(
          ranker: (request) async {
            requests.add(request);
            await Future<void>.delayed(Duration.zero);
            return [
              for (final candidate in request.candidates)
                if (candidate.food.identity.providerId == 'beta')
                  BigInt.parse('9223372036854775807')
                else
                  BigInt.parse('-9223372036854775808'),
            ];
          },
        ),
      );
      addTearDown(sdk.close);
      await sdk.setProviderPriority('alpha', 7);
      await sdk.setProviderPriority('beta', -3);
      final result = await sdk.search(
        'oats',
        options: QueryOptions(
          ranking: RankingStrategy.custom,
          profile: DataProfile.basic,
          deduplicate: false,
        ),
      );
      expect(result.items.map((item) => item.primary.identity.providerId), [
        'beta',
        'alpha',
      ]);
      final request = requests.single;
      expect(request.query, 'oats');
      expect(
        request.candidates
            .firstWhere(
              (candidate) => candidate.food.identity.providerId == 'beta',
            )
            .priority,
        -3,
      );
      expect(
        request.candidates.every(
          (candidate) => candidate.food.nutrition == null,
        ),
        isTrue,
      );
      await request.cancellation.whenCancelled;
      expect(await result.nextPage(), isNotNull);
      expect(requests, hasLength(2));
    },
  );

  test(
    'reports invalid ranker replies and cancels an in-flight ranker',
    () async {
      final entered = Completer<CancellationSignal>();
      final sdk = await OpenFoodClient.create(
        nativeLibraryPath: library,
        providers: [_Pantry('pantry')],
        config: ClientConfig(
          defaults: QueryOptions(ranking: RankingStrategy.custom),
          ranker: (request) async {
            if (request.query == 'invalid') return [];
            if (request.query == 'overflow') return [BigInt.one << 63];
            if (request.query == 'error')
              throw StateError('ranking fixture secret');
            entered.complete(request.cancellation);
            await request.cancellation.whenCancelled;
            throw const SdkError(ErrorCode.cancelled);
          },
        ),
      );
      addTearDown(sdk.close);
      for (final query in ['invalid', 'overflow', 'error']) {
        await expectLater(
          sdk.search(query),
          throwsA(_sdkError(ErrorCode.parse)),
        );
      }
      final token = sdk.cancellationToken();
      final failure = expectLater(
        sdk.search('oats', cancellation: token),
        throwsA(_sdkError(ErrorCode.cancelled)),
      );
      final signal = await entered.future;
      token.cancel();
      await failure;
      expect(signal.isCancelled, isTrue);
    },
  );

  test(
    'cancels a query while a provider is still awaiting unrelated work',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final sdk = await client([
        _Pantry(
          'pantry',
          delay: (_) async {
            entered.complete();
            await release.future;
            throw StateError('late provider failure');
          },
        ),
      ]);
      final cancellation = sdk.cancellationToken();
      final pending = sdk.search('oats', cancellation: cancellation);
      final failed = expectLater(
        pending,
        throwsA(_sdkError(ErrorCode.cancelled)),
      );
      await entered.future;
      cancellation.cancel();
      await failed;
      await sdk.close();
      release.complete();
      await Future<void>.delayed(Duration.zero);
    },
  );

  test(
    'supports per-page cancellation, FR-028 fallback, resilience inheritance, bounded ranker, and top-level helpers',
    () async {
      final topFood = await normalizeFoodJson(
        '{"identity":{"provider_id":"pantry","external_id":"top"},"name":"Top Oats","provenance":{"retrieved_at":"2026-01-02T03:04:05Z"}}',
        nativeLibraryPath: library,
      );
      expect(topFood.name, 'Top Oats');
      expect(
        await convertUnit(
          1500,
          from: Unit.milligram,
          to: Unit.gram,
          nativeLibraryPath: library,
        ),
        1.5,
      );
      final scaled = await calculateNutrition(
        _Pantry('pantry').food('001').nutrition!,
        50,
        Unit.gram,
        nativeLibraryPath: library,
      );
      expect(scaled.protein?.value, 5);

      final page2Entered = Completer<void>();
      var firstCall = true;
      final pageClient = await client([
        _Pantry(
          'paged',
          delay: (options) async {
            if (firstCall) {
              firstCall = false;
              return;
            }
            page2Entered.complete();
            await options.cancellation.whenCancelled;
            throw const SdkError(ErrorCode.cancelled);
          },
        ),
      ]);
      final firstPage = await pageClient.search('oats');
      final pageToken = pageClient.cancellationToken();
      final pendingPage2 = firstPage.nextPage(cancellation: pageToken);
      await page2Entered.future;
      pageToken.cancel();
      await expectLater(pendingPage2, throwsA(_sdkError(ErrorCode.cancelled)));

      // FR-028 fallback + inherited rate limit + Debug local_diagnostics execution
      final fallbackClient = await OpenFoodClient.create(
        nativeLibraryPath: library,
        config: ClientConfig(
          cacheEnabled: false,
          logLevel: LogLevel.debug,
          resilience: const ResilienceConfig(
            timeout: Duration(seconds: 4),
            maxRetries: 1,
            initialBackoff: Duration(milliseconds: 1),
            maxBackoff: Duration(milliseconds: 2),
            rateLimit: RateLimit(maxAttempts: 2, window: Duration(seconds: 30)),
          ),
          ranker: (request) =>
              Iterable.generate(1000000000, (index) => BigInt.from(index)),
        ),
        providers: [
          _Pantry(
            'primary',
            failure: const SdkError(ErrorCode.providerUnavailable),
          ),
          _Pantry('backup'),
        ],
      );
      addTearDown(fallbackClient.close);
      await fallbackClient.registerProvider(
        _Pantry('custom_rate'),
        config: const ProviderConfig(
          enabled: false,
          resilience: ResilienceConfig(timeout: Duration(seconds: 2)),
        ),
      );
      final routed = await fallbackClient.search(
        'oats',
        options: QueryOptions(
          providers: ['primary'],
          fallback: FallbackConfig(
            enabled: true,
            providers: ['backup'],
            triggers: [FallbackTrigger.providerUnavailable],
          ),
        ),
      );
      expect(routed.items.single.primary.identity.providerId, 'backup');

      // Infinite ranker iterable must fail fast with ErrorCode.parse without exhausting memory.
      await fallbackClient.disableProvider('primary');
      await expectLater(
        fallbackClient.search(
          'oats',
          options: QueryOptions(
            providers: ['backup'],
            ranking: RankingStrategy.custom,
          ),
        ),
        throwsA(_sdkError(ErrorCode.parse)),
      );

      // Cache policy (hit, bypassCache, clearCache) + Circuit breaker opening + Info diagnostics.
      var cachedHits = 0;
      var breakerHits = 0;
      final policyClient = await OpenFoodClient.create(
        nativeLibraryPath: library,
        config: const ClientConfig(
          cacheEnabled: true,
          cacheMaxEntries: 8,
          cacheTtl: Duration(seconds: 30),
          logLevel: LogLevel.info,
          resilience: ResilienceConfig(
            timeout: Duration(seconds: 2),
            maxRetries: 0,
            failureThreshold: 1,
            cooldown: Duration(seconds: 30),
          ),
        ),
      );
      addTearDown(policyClient.close);
      await policyClient.registerProvider(
        _Pantry(
          'cache_src',
          allowCaching: true,
          delay: (_) async => cachedHits += 1,
        ),
      );
      await policyClient.registerProvider(
        _Pantry(
          'flaky',
          failure: const SdkError(ErrorCode.providerUnavailable),
          delay: (_) async => breakerHits += 1,
        ),
      );
      await policyClient.search(
        'oats',
        options: QueryOptions(providers: ['cache_src']),
      );
      await policyClient.search(
        'oats',
        options: QueryOptions(providers: ['cache_src']),
      );
      expect(cachedHits, 1);
      await policyClient.search(
        'oats',
        options: QueryOptions(providers: ['cache_src'], bypassCache: true),
      );
      expect(cachedHits, 2);
      await policyClient.clearCache();
      await policyClient.search(
        'oats',
        options: QueryOptions(providers: ['cache_src']),
      );
      expect(cachedHits, 3);

      await policyClient.search(
        'boom',
        options: QueryOptions(providers: ['flaky']),
      );
      final tripped = await policyClient.search(
        'boom',
        options: QueryOptions(providers: ['flaky']),
      );
      expect(breakerHits, 1);
      expect(
        tripped.providerResults.single.outcome.error?.code,
        ErrorCode.providerUnavailable,
      );
    },
  );

  for (final ending in ['close', 'leave-open']) {
    test('a program with Dart callbacks exits on its own ($ending)', () async {
      final process = await Process.start(Platform.resolvedExecutable, [
        'test/fixtures/host_callbacks.dart',
        library,
        ending,
      ]);
      final output = process.stdout.transform(systemEncoding.decoder).join();
      final errors = process.stderr.transform(systemEncoding.decoder).join();
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      expect(exitCode, 0, reason: await errors);
      expect(await output, contains('found Rolled oats'));
    });
  }
}
