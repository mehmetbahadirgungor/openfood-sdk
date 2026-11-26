import 'dart:convert';

import 'sdk_api.dart';
import 'src/rust/api/comparison.dart' as api;
import 'src/rust/frb_generated.dart';

class SharedRustSdk implements MemorySdk {
  api.DartClient? _client;

  @override
  bool get available => true;

  @override
  Future<void> initialize(String baseUrl) async {
    await RustLib.init();
    _client = api.clientNew(
      baseUrl: baseUrl,
      timeoutMs: 5000,
      cacheTtlMs: 600000,
      cacheCapacity: 128,
    );
  }

  @override
  Future<void> search(String query, {required bool useCache}) async {
    final raw = await api.clientSearch(
      client: _client!,
      query: query,
      providerIds: const ['off', 'usda'],
      useCache: useCache,
      timeoutMs: 5000,
      cancellation: api.cancellationNew(),
    );
    final result = jsonDecode(raw) as Map<String, dynamic>;
    if (result['groups'] is! List) {
      throw StateError('Shared Rust SDK returned an invalid result');
    }
  }

  @override
  void dispose() {
    _client?.dispose();
    _client = null;
  }
}

MemorySdk createMemorySdk() => SharedRustSdk();
