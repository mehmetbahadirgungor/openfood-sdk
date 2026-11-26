abstract interface class MemorySdk {
  bool get available;
  Future<void> initialize(String baseUrl);
  Future<void> search(String query, {required bool useCache});
  void dispose();
}
