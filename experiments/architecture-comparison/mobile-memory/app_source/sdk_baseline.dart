import 'sdk_api.dart';

class BaselineSdk implements MemorySdk {
  @override
  bool get available => false;
  @override
  Future<void> initialize(String baseUrl) async {}
  @override
  Future<void> search(String query, {required bool useCache}) async {}
  @override
  void dispose() {}
}

MemorySdk createMemorySdk() => BaselineSdk();
