/// Independent Dart implementation used only for the comparison.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

const retrievedAt = '2026-01-01T00:00:00Z';

class ProviderFailure implements Exception {
  ProviderFailure(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

class OperationCancelled implements Exception {}

class CancellationToken {
  bool _cancelled = false;
  final Set<void Function()> _listeners = {};
  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List<void Function()>.of(_listeners)) {
      listener();
    }
    _listeners.clear();
  }

  void throwIfCancelled() {
    if (_cancelled) throw OperationCancelled();
  }

  void Function() onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  Future<void> get whenCancelled {
    if (_cancelled) return Future<void>.value();
    final completer = Completer<void>();
    final unsubscribe = onCancel(() {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future.whenComplete(unsubscribe);
  }
}

typedef AsyncProvider = Future<List<Map<String, dynamic>>> Function(
    String query, CancellationToken cancellation);

class _Provider {
  _Provider({this.callback, this.kind});
  final AsyncProvider? callback;
  final String? kind;
}

class _CacheEntry {
  _CacheEntry(this.expiresAt, this.value);
  final DateTime expiresAt;
  final Map<String, dynamic> value;
}

String? normalizeGtin(Object? value) {
  if (value is! String || !RegExp(r'^\d+$').hasMatch(value)) return null;
  if (![8, 12, 13, 14].contains(value.length)) return null;
  final digits = value.substring(0, value.length - 1).split('').reversed;
  var total = 0;
  var index = 0;
  for (final digit in digits) {
    total += int.parse(digit) * (index.isEven ? 3 : 1);
    index++;
  }
  if ((10 - total % 10) % 10 != int.parse(value[value.length - 1])) return null;
  return value.padLeft(14, '0');
}

Map<String, dynamic> _nutrient(num value, String unit) => {
      'value': value,
      'unit': unit,
      'basis': 'per_100g',
    };

List<Map<String, dynamic>> parseOff(Map<String, dynamic> document) {
  const aliases = <String, (String, String)>{
    'energy-kcal_100g': ('energy', 'kcal'),
    'proteins_100g': ('protein', 'g'),
    'carbohydrates_100g': ('carbohydrate', 'g'),
    'sugars_100g': ('sugars', 'g'),
    'fat_100g': ('fat', 'g'),
  };
  final products = (document['products'] as List<dynamic>? ?? const []);
  return products.map((raw) {
    final product = Map<String, dynamic>.from(raw as Map);
    final source = Map<String, dynamic>.from(product['nutriments'] as Map? ?? const {});
    final nutrients = <String, dynamic>{};
    for (final entry in aliases.entries) {
      final value = source[entry.key];
      if (value is num) nutrients[entry.value.$1] = _nutrient(value, entry.value.$2);
    }
    final rawBrands = product['brands'] as String? ?? '';
    return <String, dynamic>{
      'providerId': 'off',
      'externalId': product['code'].toString(),
      'gtin': normalizeGtin(product['code'].toString()),
      'name': product['product_name'] as String? ?? '',
      'brands': rawBrands.split(',').map((item) => item.trim()).where((item) => item.isNotEmpty).toList(),
      'retrievedAt': retrievedAt,
      'nutrients': nutrients,
    };
  }).toList();
}

List<Map<String, dynamic>> parseUsda(Map<String, dynamic> document) {
  const aliases = <int, (String, String)>{
    1008: ('energy', 'kcal'),
    1003: ('protein', 'g'),
    1005: ('carbohydrate', 'g'),
    2000: ('sugars', 'g'),
    1004: ('fat', 'g'),
  };
  final records = document['foods'] as List<dynamic>? ?? const [];
  return records.map((raw) {
    final record = Map<String, dynamic>.from(raw as Map);
    final nutrients = <String, dynamic>{};
    for (final itemRaw in record['foodNutrients'] as List<dynamic>? ?? const []) {
      final item = Map<String, dynamic>.from(itemRaw as Map);
      final mapping = aliases[item['nutrientId']];
      final value = item['value'];
      if (mapping != null && value is num && item['unitName'] == mapping.$2) {
        nutrients[mapping.$1] = _nutrient(value, mapping.$2);
      }
    }
    return <String, dynamic>{
      'providerId': 'usda',
      'externalId': record['fdcId'].toString(),
      'gtin': record['gtinUpc'] == null ? null : normalizeGtin(record['gtinUpc'].toString()),
      'name': record['description'] as String? ?? '',
      'brands': <String>[],
      'retrievedAt': retrievedAt,
      'nutrients': nutrients,
    };
  }).toList();
}

List<Map<String, dynamic>> _parseCustom(
    List<Map<String, dynamic>> foods, String providerId) {
  return foods.map((item) {
    if (item['providerId'] != providerId) {
      throw ProviderFailure('provider', 'custom provider returned a mismatched provider id');
    }
    return <String, dynamic>{
      'providerId': providerId,
      'externalId': item['externalId'].toString(),
      'gtin': item['gtin'] == null ? null : normalizeGtin(item['gtin']),
      'name': item['name'],
      'brands': List<String>.from(item['brands'] as List? ?? const []),
      'retrievedAt': retrievedAt,
      'nutrients': jsonDecode(jsonEncode(item['nutrients'] ?? const {})),
    };
  }).toList();
}

List<Map<String, dynamic>> aggregate(List<Map<String, dynamic>> foods) {
  final groups = <String, Map<String, dynamic>>{};
  for (final food in foods) {
    final gtin = food['gtin'] as String?;
    final key = gtin == null
        ? 'source:${food['providerId']}:${food['externalId']}'
        : 'gtin:$gtin';
    groups.putIfAbsent(key, () => {'key': key, 'gtin': gtin, 'foods': <Map<String, dynamic>>[]});
    (groups[key]!['foods'] as List<Map<String, dynamic>>).add(food);
  }
  for (final group in groups.values) {
    (group['foods'] as List<Map<String, dynamic>>).sort((a, b) {
      final left = '${a['providerId']}\u0000${a['externalId']}';
      final right = '${b['providerId']}\u0000${b['externalId']}';
      return left.compareTo(right);
    });
  }
  final keys = groups.keys.toList()..sort();
  return keys.map((key) => groups[key]!).toList();
}

List<Map<String, dynamic>> processDocuments(String offJson, String usdaJson) {
  final off = Map<String, dynamic>.from(jsonDecode(offJson) as Map);
  final usda = Map<String, dynamic>.from(jsonDecode(usdaJson) as Map);
  return aggregate([...parseOff(off), ...parseUsda(usda)]);
}

class Client {
  Client({
    required String baseUrl,
    this.timeoutMs = 1000,
    this.cacheTtlMs = 1000,
    this.cacheCapacity = 128,
  }) : baseUrl = baseUrl.replaceFirst(RegExp(r'/$'), '') {
    _providers['off'] = _Provider(kind: 'off');
    _providers['usda'] = _Provider(kind: 'usda');
  }

  final String baseUrl;
  final int timeoutMs;
  final int cacheTtlMs;
  final int cacheCapacity;
  final HttpClient _http = HttpClient();
  final Map<String, _Provider> _providers = {};
  final LinkedHashMap<String, _CacheEntry> _cache = LinkedHashMap();

  bool register(String providerId, AsyncProvider callback) {
    if (providerId.isEmpty || _providers.containsKey(providerId)) return false;
    _providers[providerId] = _Provider(callback: callback);
    return true;
  }

  bool remove(String providerId) => _providers.remove(providerId) != null;

  void clearCache() => _cache.clear();

  Future<Map<String, dynamic>> _fetch(
      String providerId, String query, int deadlineMs, CancellationToken token) async {
    token.throwIfCancelled();
    final uri = Uri.parse('$baseUrl/$providerId').replace(queryParameters: {'query': query});
    final request = await _http.getUrl(uri);
    final removeAbort = token.onCancel(() => request.abort());
    try {
      final response = await request.close().timeout(Duration(milliseconds: deadlineMs), onTimeout: () {
        request.abort();
        throw ProviderFailure('timeout', 'provider exceeded request deadline');
      });
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ProviderFailure('http', 'HTTP ${response.statusCode}');
      }
      final body = await utf8.decoder.bind(response).join().timeout(Duration(milliseconds: deadlineMs), onTimeout: () {
        request.abort();
        throw ProviderFailure('timeout', 'provider exceeded request deadline');
      });
      try {
        return Map<String, dynamic>.from(jsonDecode(body) as Map);
      } on FormatException {
        throw ProviderFailure('parse', 'invalid JSON response');
      }
    } on OperationCancelled {
      rethrow;
    } finally {
      removeAbort();
    }
  }

  Future<List<Map<String, dynamic>>> _invoke(
      String providerId, _Provider provider, String query, int deadlineMs, CancellationToken token) async {
    if (provider.kind != null) {
      final document = await _fetch(providerId, query, deadlineMs, token);
      return provider.kind == 'off' ? parseOff(document) : parseUsda(document);
    }
    final custom = await provider.callback!(query, token);
    token.throwIfCancelled();
    return _parseCustom(custom, providerId);
  }

  Future<Map<String, dynamic>> _runProvider(
      String providerId, _Provider provider, String query, int deadlineMs,
      CancellationToken? outerToken) async {
    final childToken = CancellationToken();
    final unsubscribe = outerToken?.onCancel(childToken.cancel);
    var didTimeout = false;
    final timeoutCompleter = Completer<List<Map<String, dynamic>>>();
    final timer = Timer(Duration(milliseconds: deadlineMs), () {
      didTimeout = true;
      childToken.cancel();
      if (!timeoutCompleter.isCompleted) {
        timeoutCompleter.completeError(ProviderFailure('timeout', 'provider exceeded request deadline'));
      }
    });
    try {
      final foods = await Future.any([
        _invoke(providerId, provider, query, deadlineMs, childToken),
        timeoutCompleter.future,
      ]);
      return {'foods': foods, 'status': {'providerId': providerId, 'status': 'success', 'error': null}};
    } catch (error) {
      if (outerToken?.isCancelled ?? false) throw OperationCancelled();
      if (error is OperationCancelled && !didTimeout) throw error;
      final failure = didTimeout
          ? ProviderFailure('timeout', 'provider exceeded request deadline')
          : error is ProviderFailure
              ? error
              : ProviderFailure('provider', error.toString());
      return {
        'foods': <Map<String, dynamic>>[],
        'status': {
          'providerId': providerId,
          'status': 'error',
          'error': {'code': failure.code, 'message': failure.message},
        },
      };
    } finally {
      timer.cancel();
      unsubscribe?.call();
    }
  }

  Future<Map<String, dynamic>> search(
    String query, {
    List<String>? providerIds,
    bool useCache = true,
    int? timeoutMs,
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final ids = (providerIds ?? _providers.keys.toList())
        .where(_providers.containsKey)
        .toSet()
        .toList()
      ..sort();
    final snapshot = ids.map((id) => MapEntry(id, _providers[id]!)).toList();
    final key = '${query.trim().toLowerCase()}\u0000${ids.join(',')}';
    final now = DateTime.now();
    final cached = _cache[key];
    if (useCache && cached != null && cached.expiresAt.isAfter(now)) {
      _cache.remove(key);
      _cache[key] = cached;
      return jsonDecode(jsonEncode({...cached.value, 'cacheHit': true})) as Map<String, dynamic>;
    }
    final deadline = timeoutMs ?? this.timeoutMs;
    final pending = snapshot.map((entry) =>
        _runProvider(entry.key, entry.value, query, deadline, cancellation)).toList();
    List<Map<String, dynamic>> outcomes;
    try {
      outcomes = await Future.wait(pending);
    } catch (_) {
      cancellation?.cancel();
      rethrow;
    }
    cancellation?.throwIfCancelled();
    final foods = outcomes.expand((item) => item['foods'] as List<Map<String, dynamic>>).toList();
    final providers = outcomes.map((item) => item['status'] as Map<String, dynamic>).toList()
      ..sort((a, b) => (a['providerId'] as String).compareTo(b['providerId'] as String));
    final result = <String, dynamic>{
      'groups': aggregate(foods),
      'providers': providers,
      'cacheHit': false,
    };
    if (useCache && cacheCapacity > 0 && cacheTtlMs > 0 &&
        providers.every((item) => item['status'] == 'success')) {
      _cache[key] = _CacheEntry(now.add(Duration(milliseconds: cacheTtlMs)),
          jsonDecode(jsonEncode(result)) as Map<String, dynamic>);
      while (_cache.length > cacheCapacity) {
        _cache.remove(_cache.keys.first);
      }
    }
    return result;
  }

  void close() => _http.close(force: true);
}
