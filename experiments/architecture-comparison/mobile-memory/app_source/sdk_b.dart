import 'sdk_api.dart';
import 'sdk_b_impl.dart';

class PureDartSdk implements MemorySdk {
  Client? _client;

  @override
  bool get available => true;

  @override
  Future<void> initialize(String baseUrl) async {
    _client = Client(
      baseUrl: baseUrl,
      timeoutMs: 5000,
      cacheTtlMs: 600000,
      cacheCapacity: 128,
    );
  }

  @override
  Future<void> search(String query, {required bool useCache}) async {
    final result = await _client!.search(
      query,
      providerIds: const ['off', 'usda'],
      useCache: useCache,
      timeoutMs: 5000,
    );
    if (result['groups'] is! List) {
      throw StateError('Pure Dart SDK returned an invalid result');
    }
  }

  @override
  void dispose() {
    _client?.close();
    _client = null;
  }
}

MemorySdk createMemorySdk() => PureDartSdk();
