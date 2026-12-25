import 'dart:convert';
import 'dart:io';

import 'package:openfood/src/models.dart';
import 'package:test/test.dart';

Map<String, Object?> _food() => {
  'identity': {
    'provider_id': 'fixture',
    'external_id': '000123',
    'gtin': '036000291452',
  },
  'name': 'Example oat drink',
  'provenance': {
    'retrieved_at': '2026-01-02T03:04:05.125000001+03:00',
    'updated_at': '2025-12-31T17:40Z',
    'license': 'CC0-1.0',
  },
  'brands': ['Example'],
  'food_type': 'branded',
  'nutrition': {
    'sets': [
      {
        'amount': 100,
        'unit': 'g',
        'basis': 'standard_amount',
        'preparation': 'as_sold',
        'nutrients': {
          'protein': {'value': 5, 'unit': 'g'},
        },
      },
      {
        'amount': 100,
        'unit': 'g',
        'basis': 'standard_amount',
        'preparation': {'other': 'fortified'},
        'provider_recommended': true,
        'nutrients': {
          'protein': {
            'value': 0,
            'unit': 'g',
            'kind': 'reported',
            'source': {'index': 0, 'reference': '100 g'},
            'qualifier': {'other': 'source-specific flag'},
          },
          'sugars': null,
        },
      },
      {
        'amount': 100,
        'unit': 'mL',
        'basis': 'standard_amount',
        'nutrients': {
          'vitamin_b12': {'value': 22, 'unit': 'µg'},
        },
      },
      {
        'amount': 1,
        'unit': 'glass',
        'basis': 'serving',
        'serving_id': 'glass',
        'nutrients': {
          'fixture:unmapped': {'value': 1, 'unit': 'IU'},
        },
      },
    ],
  },
  'servings': [
    {'id': 'glass', 'amount': 1, 'unit': 'glass', 'volume_ml': 250},
  ],
  'ingredients': {
    'text': 'Water, oats',
    'items': ['Water', 'oats'],
  },
  'allergens': {
    'contains': ['oats'],
    'traces': <String>[],
  },
  'additives': <String>[],
  'media': [
    {'url': 'https://example.test/image.jpg', 'role': 'front'},
  ],
  'packaging': [
    {'shape': 'carton', 'material': 'paper'},
  ],
  'localization': {
    'language': 'en',
    'variants': {
      'fr': {'name': 'Boisson à l’avoine'},
    },
  },
  'extensions': {
    'fixture': {
      'grades': [
        {'grade': 'example'},
        null,
      ],
    },
  },
  'raw_data': ' {"upstream": true, "number": 0.00}\n',
  'future_field': true,
};

void main() {
  test('food retains typed data, source metadata and exact upstream text', () {
    final food = Food.fromJson(_food());
    expect(food.identity.externalId, '000123');
    expect(food.gtin, Gtin('00036000291452'));
    expect(food.provenance.retrievedAt, DateTime.utc(2026, 1, 2, 0, 4, 5, 125));
    expect(food.provenance.retrievedAt.isUtc, isTrue);
    expect(food.provenance.updatedAt, DateTime.utc(2025, 12, 31, 17, 40));
    expect(food.localization?.variants['fr']?.name, 'Boisson à l’avoine');
    expect(food.ingredients?.items, ['Water', 'oats']);
    expect(food.allergens?.traces, isEmpty);
    expect(food.additives, isEmpty);
    expect(food.media?.single.role, 'front');
    expect(food.packaging?.single.material, 'paper');
    expect(food.servings?.single.volumeMl, 250);
    expect(food.servings?.single.weightG, isNull);

    final nutrition = food.nutrition!;
    final preferred = nutrition.per100g!;
    expect(preferred.protein?.value, 0);
    expect(preferred.get('protein'), same(preferred.protein));
    expect(preferred.protein?.kind, NutrientValueKind.reported);
    expect(preferred.protein?.qualifier?.description, 'source-specific flag');
    expect(preferred.protein?.source?.index, BigInt.zero);
    expect(preferred.preparation.description, 'fortified');
    expect(preferred.sugars, isNull);
    expect(nutrition.sets.first.protein?.value, 5);
    expect(nutrition.per100ml?.vitaminB12?.unit, Unit.microgram);
    expect(nutrition.serving('glass'), same(nutrition.perServing));
    expect(nutrition.perServing?.unit, Unit('glass'));
    expect(
      nutrition.perServing?.get('fixture:unmapped')?.unit,
      Unit.internationalUnit,
    );

    final wire = food.toJson();
    expect(wire.containsKey('future_field'), isFalse);
    expect((wire['identity'] as Map)['gtin'], '00036000291452');
    expect(
      (wire['provenance'] as Map)['retrieved_at'],
      '2026-01-02T00:04:05.125000001Z',
    );
    expect((wire['provenance'] as Map)['updated_at'], '2025-12-31T17:40:00Z');
    expect(wire['raw_data'], ' {"upstream": true, "number": 0.00}\n');
    expect(
      Food.fromJson(
        jsonDecode(jsonEncode(wire)) as Map<String, Object?>,
      ).toJson(),
      wire,
    );
  });

  test(
    'collections are immutable and query overrides preserve explicit empties',
    () {
      final json = _food();
      final food = Food.fromJson(json);
      final modelGrades = food.extensions!['fixture']!['grades'] as List;
      final wireGrades =
          ((json['extensions'] as Map)['fixture'] as Map)['grades'] as List;
      (wireGrades.first as Map)['grade'] = 'changed';
      wireGrades.clear();
      expect(modelGrades, [
        {'grade': 'example'},
        null,
      ]);
      expect(() => modelGrades.clear(), throwsUnsupportedError);
      expect(
        () => (modelGrades.first as Map)['grade'] = 'changed',
        throwsUnsupportedError,
      );
      expect(() => food.brands!.clear(), throwsUnsupportedError);
      expect(() => food.nutrition!.sets.clear(), throwsUnsupportedError);
      expect(
        () => food.nutrition!.per100g!.nutrients.clear(),
        throwsUnsupportedError,
      );

      final providers = ['fixture'];
      final options = QueryOptions(
        providers: providers,
        fields: [],
        nutrients: [],
        includeRawData: false,
        fallbackLanguages: [],
        ranking: RankingStrategy.defaultOrder,
      );
      providers.clear();
      final wire = ModelCodec.encodeQueryOptions(options);
      expect(wire, {
        'providers': ['fixture'],
        'fields': [],
        'nutrients': [],
        'include_raw_data': false,
        'fallback_languages': [],
        'ranking': 'default',
      });
      expect(
        ModelCodec.encodeQueryOptions(ModelCodec.decodeQueryOptions(wire)),
        wire,
      );
      expect(
        ModelCodec.encodeQueryOptions(
          QueryOptions(
            profile: DataProfile.custom,
            fields: [FoodField.foodType],
            nutrients: [Nutrient.protein, Nutrient('fixture:unmapped')],
          ),
        ),
        {
          'profile': 'custom',
          'fields': ['food_type'],
          'nutrients': ['protein', 'fixture:unmapped'],
        },
      );
    },
  );

  test('invalid inputs are rejected and null remains distinct from empty', () {
    final json = _food()
      ..['nutrition'] = null
      ..['food_type'] = 'future_food_type';
    final food = Food.fromJson(json);
    expect(food.nutrition, isNull);
    expect(food.foodType, FoodType.unknown);
    expect(food.toJson().containsKey('nutrition'), isFalse);
    expect(food.toJson()['additives'], isEmpty);
    expect(() => Gtin('036000291453'), throwsFormatException);
    expect(() => Unit(' g'), throwsFormatException);
    expect(() => Nutrient('not-a-standard-id'), throwsFormatException);
    expect(
      () => ModelCodec.decodeNutritionSet({
        'nutrients': {'invalid-id': null},
      }),
      throwsFormatException,
    );
    expect(
      () => ModelCodec.decodeNutritionSet({'basis': null, 'nutrients': {}}),
      throwsFormatException,
    );
    expect(
      () => Food.fromJson(
        json
          ..['servings'] = [
            {'id': 'glass', 'amount': 1, 'unit': 'glass'},
            {'id': 'glass', 'amount': 2, 'unit': 'glass'},
          ],
      ),
      throwsFormatException,
    );
    expect(
      () => Food.fromJson(
        _food()..['provenance'] = {'retrieved_at': '2026-02-31T00:00:00Z'},
      ),
      throwsFormatException,
    );
    final ancient = Food.fromJson(
      _food()..['provenance'] = {'retrieved_at': '-000001-01-01T00:00:00Z'},
    );
    expect(
      (ancient.toJson()['provenance'] as Map)['retrieved_at'],
      '-000001-01-01T00:00:00Z',
    );
  });

  test('text validation uses Unicode White_Space and retains the BOM', () {
    const bom = '\ufeff';
    const space = '\u2007';
    expect(Unit('${bom}g$bom').code, '${bom}g$bom');
    expect(() => Unit('${space}g'), throwsFormatException);
    expect(() => Unit('g$space'), throwsFormatException);
    expect(FoodIdentity(providerId: bom, externalId: bom).externalId, bom);
    expect(
      () => FoodIdentity(providerId: space, externalId: 'valid'),
      throwsFormatException,
    );
    expect(Nutrient('$bom:$bom').id, '$bom:$bom');
    expect(() => Nutrient('$space:unit'), throwsFormatException);
  });

  test('UTC timestamps match the Rust model range', () {
    for (final timestamp in [
      '-009999-01-02T01:59:59Z',
      '9999-12-30T22:00:00.999999999Z',
    ]) {
      final food = Food.fromJson(
        _food()..['provenance'] = {'retrieved_at': timestamp},
      );
      expect((food.toJson()['provenance'] as Map)['retrieved_at'], timestamp);
    }
    for (final timestamp in [
      '-009999-01-02T01:59:58.999999999Z',
      '-009999-01-01T00:00:00Z',
      '9999-12-30T22:00:01Z',
      '9999-12-31T23:59:59Z',
    ]) {
      expect(
        () => Food.fromJson(
          _food()..['provenance'] = {'retrieved_at': timestamp},
        ),
        throwsFormatException,
      );
    }
  });

  test('typed unsigned integers preserve all 64 bits on both platforms', () {
    const maxDecimal = '18446744073709551615';
    final max = (BigInt.one << 64) - BigInt.one;
    expect(ModelCodec.decodeUint64(maxDecimal), max);
    expect(ModelCodec.encodeUint64(max), maxDecimal);
    expect(
      ModelCodec.encodeUint64(BigInt.from(0x1fffffffffffff)),
      0x1fffffffffffff,
    );
    for (final invalid in [-1, 1.5, '1.5', '+1', '18446744073709551616']) {
      expect(() => ModelCodec.decodeUint64(invalid), throwsFormatException);
    }
    if (identical(0, 0.0)) {
      expect(
        () => ModelCodec.decodeUint64(0x20000000000000),
        throwsFormatException,
      );
    } else {
      expect(
        ModelCodec.decodeUint64(0x20000000000000),
        BigInt.from(0x20000000000000),
      );
    }
    expect(
      () => ModelCodec.encodeUint64(max + BigInt.one),
      throwsFormatException,
    );
    expect(() => ModelCodec.encodeUint64(-BigInt.one), throwsFormatException);

    final search = ModelCodec.decodeSearchResult({
      'items': [],
      'total_count': maxDecimal,
      'has_next_page': false,
      'provider_results': [
        {
          'provider_id': 'fixture',
          'outcome': {
            'status': 'partial',
            'retrieved_count': 0,
            'total_count': maxDecimal,
            'error': {
              'code': 'rate_limit',
              'details': {'retry_after_millis': maxDecimal},
            },
          },
        },
      ],
    });
    final outcome = search.providerResults.single.outcome;
    expect(search.totalCount, max);
    expect(outcome.totalCount, max);
    expect(outcome.error?.details.retryAfterMillis, max);
    expect(outcome.error?.details.retryAfter, isNull);
    expect(ModelCodec.encodeSearchResult(search)['total_count'], maxDecimal);

    final nutrient = ModelCodec.decodeNutrientAmount({
      'value': 0,
      'unit': 'g',
      'source': {'index': maxDecimal},
    });
    expect(nutrient.source?.index, max);
    expect(
      (ModelCodec.encodeNutrientAmount(nutrient)['source'] as Map)['index'],
      maxDecimal,
    );
  });

  test(
    'search and lookup retain provider outcomes and defer pagination',
    () async {
      const failure = {
        'code': 'rate_limit',
        'details': {'http_status': 429, 'retry_after_millis': 1250},
      };
      final next = ModelCodec.decodeSearchResult({
        'items': [],
        'total_count': 0,
        'has_next_page': false,
        'provider_results': [],
      });
      final search = ModelCodec.decodeSearchResult({
        'items': [
          {
            'primary': _food(),
            'alternatives': [_food()],
          },
        ],
        'total_count': null,
        'has_next_page': true,
        'provider_results': [
          {
            'provider_id': 'fixture',
            'outcome': {
              'status': 'success',
              'retrieved_count': 0,
              'total_count': 0,
            },
          },
          {
            'provider_id': 'alternative',
            'outcome': {
              'status': 'partial',
              'retrieved_count': 1,
              'error': failure,
            },
          },
        ],
      }, nextPage: (_) async => next);
      expect(search.items.single.alternatives, hasLength(1));
      expect(search.totalCount, isNull);
      expect(search.providerResults.first.outcome.retrievedCount, 0);
      final error = search.providerResults.last.outcome.error!;
      expect(error.code.value, 'rate_limit');
      expect(error.details.retryAfter, const Duration(milliseconds: 1250));
      expect(search.isPartial, isTrue);
      expect(await search.nextPage(), same(next));
      expect(await next.nextPage(), isNull);
      final lookup = ModelCodec.decodeLookupResult({
        'items': [],
        'provider_results': [
          {
            'provider_id': 'fixture',
            'outcome': {'status': 'failed', 'error': failure},
          },
        ],
      });
      expect(lookup.items, isEmpty);
      expect(lookup.isPartial, isFalse);
      expect(lookup.providerResults.single.outcome, isA<ProviderFailure>());
    },
  );

  test('batch preserves duplicate IDs and distinct individual outcomes', () {
    final result = ModelCodec.decodeBatchResult({
      'provider_id': 'fixture',
      'items': [
        {
          'external_id': '000123',
          'outcome': {'status': 'found', 'food': _food()},
        },
        {
          'external_id': 'absent',
          'outcome': {'status': 'not_found'},
        },
        {
          'external_id': '000123',
          'outcome': {
            'status': 'failed',
            'error': {
              'code': 'invalid_request',
              'details': {'invalid_request': 'invalid_external_id'},
            },
          },
        },
      ],
    });
    expect(result.items.map((item) => item.externalId), [
      '000123',
      'absent',
      '000123',
    ]);
    expect(result.items.first.outcome.food?.name, 'Example oat drink');
    expect(result.items[1].outcome.status, BatchItemStatus.notFound);
    expect(
      result.items.last.outcome.error?.details.invalidRequest,
      InvalidRequestReason.invalidExternalId,
    );
    expect(result.isPartial, isTrue);
    final item = ModelCodec.encodeBatchItem(result.items.last);
    expect(ModelCodec.encodeBatchItem(ModelCodec.decodeBatchItem(item)), item);
  });

  test(
    'provider metadata retains capabilities, restrictions and known status',
    () {
      const capabilities = ProviderCapabilities(
        textSearch: true,
        idLookup: true,
        filters: FilterCapabilities(category: true),
        localization: LocalizationCapabilities(language: true),
        maxPageSize: 20,
        restrictions: ProviderRestrictions(allowExtensions: true),
      );
      final provider = ModelCodec.decodeProviderInfo({
        'id': 'fixture',
        'enabled': false,
        'priority': -4,
        'capabilities': ModelCodec.encodeProviderCapabilities(capabilities),
        'status': 'rate_limited',
      });
      expect(provider.capabilities.batchSupport, BatchSupport.sdkEmulated);
      expect(provider.capabilities.filters.category, isTrue);
      expect(provider.capabilities.localization.language, isTrue);
      expect(provider.capabilities.maxPageSize, 20);
      expect(provider.capabilities.restrictions.allowExtensions, isTrue);
      expect(provider.capabilities.restrictions.allowRawData, isFalse);
      expect(provider.status, ProviderStatus.rateLimited);
      expect(provider.priority, -4);
      expect(provider.enabled, isFalse);
    },
  );

  test(
    'supports FallbackConfig wire format, rejects negative nutrients, and maps unknown basis/kind',
    () {
      final options = QueryOptions(
        fallback: FallbackConfig(
          enabled: true,
          providers: ['usda'],
          triggers: [
            FallbackTrigger.providerUnavailable,
            FallbackTrigger.parse,
          ],
          maxAttempts: 1,
        ),
      );
      final encoded = ModelCodec.encodeQueryOptions(options);
      expect(encoded['fallback'], {
        'enabled': true,
        'providers': ['usda'],
        'triggers': ['provider_unavailable', 'parse'],
        'max_attempts': 1,
      });
      final decoded = ModelCodec.decodeQueryOptions(encoded);
      expect(decoded.fallback?.enabled, isTrue);
      expect(decoded.fallback?.providers, ['usda']);
      expect(decoded.fallback?.maxAttempts, 1);

      expect(
        () => NutrientAmount(value: -1, unit: Unit.gram),
        throwsFormatException,
      );
      final negZero = NutrientAmount(value: -0.0, unit: Unit.gram);
      expect(negZero.value.isNegative, isFalse);

      final unknownSet = ModelCodec.decodeNutritionSet({
        'basis': 'future_basis',
        'nutrients': {
          'protein': {'value': 1, 'unit': 'g', 'kind': 'future_kind'},
        },
      });
      expect(unknownSet.basis, NutritionBasis.unknown);
      expect(unknownSet.protein?.kind, NutrientValueKind.unknown);
    },
  );

  test('decodes shared tests/fixtures/common/food.json cleanly', () {
    final candidates = [
      File('tests/fixtures/common/food.json'),
      File('../../tests/fixtures/common/food.json'),
      File('../../../tests/fixtures/common/food.json'),
    ];
    final fixture = candidates.firstWhere(
      (file) => file.existsSync(),
      orElse: () => throw StateError('Missing common/food.json fixture'),
    );
    final raw = jsonDecode(fixture.readAsStringSync()) as Map<String, Object?>;
    final food = Food.fromJson(raw);
    expect(food.name, 'Example oat drink');
    expect(food.identity.providerId, 'fixture');
    expect(food.gtin?.value, '00036000291452');
    expect(food.provenance.license, 'CC0-1.0');
    expect(food.foodType, FoodType.branded);
    expect(food.localization?.variants['fr']?.name, 'Boisson à l’avoine');
    expect(food.nutrition?.per100g?.protein?.value, 0);
    expect(food.nutrition?.per100g?.calcium?.value, 8);
    expect(food.nutrition?.per100ml?.unit, Unit.milliliter);
    expect(food.nutrition?.perServing?.servingId, 'glass');
    expect(food.nutrition?.serving('glass')?.basis, NutritionBasis.serving);
    expect(food.toJson()['name'], 'Example oat drink');
  });
}
