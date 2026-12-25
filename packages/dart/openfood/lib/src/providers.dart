part of '../openfood.dart';

/// Provider methods receive resolved projection and localization information.
final class ProviderRequestOptions {
  ProviderRequestOptions._(QueryOptions options, this.cancellation)
    : fields = options.fields ?? const {},
      nutrients = options.nutrients,
      includeExtensions = options.includeExtensions ?? false,
      includeRawData = options.includeRawData ?? false,
      language = options.language,
      country = options.country,
      languageFallback = options.languageFallback ?? LanguageFallback.original,
      fallbackLanguages = options.fallbackLanguages ?? const [];

  final Set<FoodField> fields;
  final Set<Nutrient>? nutrients;
  final bool includeExtensions;
  final bool includeRawData;
  final String? language;
  final String? country;
  final LanguageFallback languageFallback;
  final List<String> fallbackLanguages;
  final CancellationSignal cancellation;
}

/// A search that the SDK routes to a [FoodProvider].
final class ProviderSearchRequest {
  const ProviderSearchRequest({
    required this.query,
    required this.pageSize,
    this.cursor,
    this.filters,
  });

  final String query;
  final int pageSize;
  final String? cursor;
  final SearchFilters? filters;
}

/// One page of records returned by [FoodProvider.search].
final class ProviderSearchPage {
  ProviderSearchPage({
    Iterable<Food> foods = const [],
    this.totalCount,
    this.nextCursor,
    this.partialError,
  }) : foods = List.unmodifiable(foods);

  final List<Food> foods;
  final BigInt? totalCount;
  final String? nextCursor;
  final SdkError? partialError;

  Map<String, Object?> _toJson() => {
    'foods': foods.map((food) => food.toJson()).toList(growable: false),
    'total_count': totalCount == null
        ? null
        : ModelCodec.encodeUint64(totalCount!),
    'next_cursor': nextCursor,
    'partial_error': partialError == null
        ? null
        : ModelCodec.encodeSdkError(partialError!),
  };
}

/// Records returned by [FoodProvider.getByBarcode].
final class ProviderBarcodeResult {
  ProviderBarcodeResult({Iterable<Food> foods = const [], this.partialError})
    : foods = List.unmodifiable(foods);

  final List<Food> foods;
  final SdkError? partialError;

  Map<String, Object?> _toJson() => {
    'foods': foods.map((food) => food.toJson()).toList(growable: false),
    'partial_error': partialError == null
        ? null
        : ModelCodec.encodeSdkError(partialError!),
  };
}

/// A provider that can be installed in a client registry.
sealed class ProviderRegistration {
  const ProviderRegistration();

  String get id;
}

/// Registration for a trusted, separately installed native provider library.
/// The library path is absolute and its capabilities are read during registration.
base class NativeFoodProvider extends ProviderRegistration {
  NativeFoodProvider({
    required this.id,
    required String libraryPath,
    required Map<String, Object?> configuration,
  }) : _libraryPath = libraryPath,
       _configurationJson = jsonEncode(configuration);

  @override
  final String id;
  final String _libraryPath;
  final String _configurationJson;

  /// Resolves the prebuilt library included in a provider package for this ABI.
  static Future<String> libraryInPackage({
    required String package,
    required String stem,
  }) async {
    final path = await bundledNativeLibraryPath(package, stem);
    if (path == null) {
      throw UnsupportedError(
        'No $package native library is bundled for this platform.',
      );
    }
    return path;
  }
}

/// Registration for a provider module loaded by the application's Web bootstrap.
final class WebFoodProvider extends ProviderRegistration {
  WebFoodProvider({
    required this.id,
    required Map<String, Object?> configuration,
  }) : _configurationJson = jsonEncode(configuration);

  @override
  final String id;
  final String _configurationJson;
}

/// Implement the operations declared in [capabilities].
///
/// Async operations may overlap. Observe the supplied cancellation signal when
/// waiting for I/O, and use [SdkError] to return a structured failure.
abstract class FoodProvider extends ProviderRegistration {
  const FoodProvider();

  ProviderCapabilities get capabilities;

  Future<ProviderSearchPage> search(
    ProviderSearchRequest request,
    ProviderRequestOptions options,
  ) async => throw _unsupportedOperation();

  Future<ProviderBarcodeResult> getByBarcode(
    Gtin barcode,
    ProviderRequestOptions options,
  ) async => throw _unsupportedOperation();

  Future<Food?> getById(
    String externalId,
    ProviderRequestOptions options,
  ) async => throw _unsupportedOperation();

  Future<List<BatchItem>> getBatch(
    List<String> externalIds,
    ProviderRequestOptions options,
  ) async => throw _unsupportedOperation();
}

SdkError _unsupportedOperation() =>
    const SdkError(ErrorCode.unsupportedOperation);

Future<wire.BridgeProviderResponse> _invokeProvider(
  FoodProvider provider,
  wire.BridgeProviderRequest request,
  wire.BridgeCancellation cancellation,
) {
  final signal = _AttemptCancellation(cancellation);
  const cancelled = wire.BridgeProviderResponse(
    error: wire.BridgeError(code: wire.BridgeErrorCode.cancelled),
  );
  return _runHostCallback(
    signal,
    cancelled,
    () => _completeProvider(provider, request, signal),
  );
}

Future<T> _runHostCallback<T>(
  CancellationSignal signal,
  T cancelled,
  Future<T> Function() work,
) {
  if (signal.isCancelled) return Future.value(cancelled);
  return Future.any([signal.whenCancelled.then((_) => cancelled), work()]);
}

Future<wire.BridgeProviderResponse> _completeProvider(
  FoodProvider provider,
  wire.BridgeProviderRequest request,
  CancellationSignal cancellation,
) async {
  try {
    final options = ProviderRequestOptions._(
      ModelCodec.decodeQueryOptions(_object(request.optionsJson)),
      cancellation,
    );
    final filtersJson = request.filtersJson;
    final Object? payload = switch (request.operation) {
      wire.BridgeProviderOperation.search => (await provider.search(
        ProviderSearchRequest(
          query: request.query!,
          pageSize: request.pageSize!,
          cursor: request.cursor,
          filters: filtersJson == null
              ? null
              : ModelCodec.decodeSearchFilters(_object(filtersJson)),
        ),
        options,
      ))._toJson(),
      wire.BridgeProviderOperation.barcode => (await provider.getByBarcode(
        Gtin(request.barcode!),
        options,
      ))._toJson(),
      wire.BridgeProviderOperation.id => (await provider.getById(
        request.externalIds.single,
        options,
      ))?.toJson(),
      wire.BridgeProviderOperation.batch => (await provider.getBatch(
        List.unmodifiable(request.externalIds),
        options,
      )).map(ModelCodec.encodeBatchItem).toList(growable: false),
    };
    return wire.BridgeProviderResponse(payloadJson: jsonEncode(payload));
  } catch (error) {
    return wire.BridgeProviderResponse(error: _hostFailure(error));
  }
}

wire.BridgeError _hostFailure(Object error) {
  if (error is! SdkError) {
    // Always complete the callback without serializing a Dart exception.
    return const wire.BridgeError(code: wire.BridgeErrorCode.parse);
  }
  final details = error.details;
  final status = details.httpStatus;
  final retryMillis = details.retryAfterMillis;
  return wire.BridgeError(
    code: wire.BridgeErrorCode.values.byName(error.code.name),
    httpStatus: status != null && status >= 100 && status <= 599
        ? status
        : null,
    retryAfterMillis:
        retryMillis != null &&
            !retryMillis.isNegative &&
            retryMillis.bitLength <= 64
        ? retryMillis
        : null,
    invalidRequest: details.invalidRequest == null
        ? null
        : _snakeCase(details.invalidRequest!.name),
  );
}
