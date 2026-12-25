part of '../openfood.dart';

Future<void>? _bridgeInitialization;
String? _loadedNativeLibrary;

Future<void> _initializeBridge(String? path) async {
  final existing = _bridgeInitialization;
  if (existing != null) {
    if (path != null && path != _loadedNativeLibrary) {
      throw StateError(
        'The Dart isolate already selected an OpenFood library.',
      );
    }
    return existing;
  }
  final initialization = _loadBridge(path);
  _bridgeInitialization = initialization;
  _loadedNativeLibrary = path;
  try {
    await initialization;
  } catch (_) {
    _bridgeInitialization = null;
    _loadedNativeLibrary = null;
    rethrow;
  }
}

Future<void> _loadBridge(String? path) async {
  final library = await loadOpenFoodLibrary(path);
  await RustLib.init(externalLibrary: library, api: createBridgeApi(library));
}

/// The lifecycle state of an [OpenFoodClient].
enum ClientLifecycle { created, active, closing, closed }

/// A read-only cancellation signal. Attempt signals also end when the SDK
/// finishes a provider or ranking callback successfully.
sealed class CancellationSignal implements RequestCancellation {
  CancellationSignal._(this._bridge);

  final wire.BridgeCancellation _bridge;

  @override
  bool get isCancelled =>
      wire.bridgeCancellationIsCancelled(cancellation: _bridge);

  @override
  Future<void> get whenCancelled =>
      wire.bridgeCancellationWait(cancellation: _bridge);
}

/// Cancels the operations it is passed to.
///
/// Create one with [OpenFoodClient.cancellationToken].
final class CancellationToken extends CancellationSignal {
  CancellationToken._() : super._(wire.bridgeCancellationCreate());

  bool _disposed = false;

  /// Requests cooperative cancellation of operations that use this token.
  void cancel() {
    if (!_disposed) {
      wire.bridgeCancellationCancel(cancellation: _bridge);
    }
  }

  void _dispose() {
    if (!_disposed) {
      _disposed = true;
      _bridge.dispose();
    }
  }
}

final class _AttemptCancellation extends CancellationSignal {
  _AttemptCancellation(wire.BridgeCancellation bridge) : super._(bridge);
}

/// An independent registry of food providers and their query settings.
final class OpenFoodClient {
  OpenFoodClient._(this._bridge);

  final wire.BridgeClient _bridge;

  /// Initializes the binding in this Dart isolate and opens an independent client.
  /// Provider registration performs no network operations.
  static Future<OpenFoodClient> create({
    ClientConfig? config,
    Iterable<ProviderRegistration> providers = const [],
    String? nativeLibraryPath,
  }) async {
    await _initializeBridge(nativeLibraryPath);
    final wireConfig = config?._toWire();
    final ranker = config?.ranker;
    final client = OpenFoodClient._(
      ranker == null
          ? _callSync(() => wire.bridgeClientCreate(config: wireConfig))
          : await _call(
              () => wire.bridgeClientCreateWithRanker(
                config: wireConfig,
                callback: (request, cancellation) =>
                    _invokeRanker(ranker, request, cancellation),
              ),
            ),
    );
    try {
      for (final provider in providers) {
        await client.registerProvider(provider);
      }
      return client;
    } catch (_) {
      await client.close();
      rethrow;
    }
  }

  /// Creates a token that can cancel requests independently of the client.
  CancellationToken cancellationToken() => CancellationToken._();

  Future<ClientLifecycle> get lifecycle => _call(() async {
    final lifecycle = await wire.bridgeClientLifecycle(client: _bridge);
    return switch (lifecycle) {
      wire.BridgeLifecycle.created => ClientLifecycle.created,
      wire.BridgeLifecycle.active => ClientLifecycle.active,
      wire.BridgeLifecycle.closing => ClientLifecycle.closing,
      wire.BridgeLifecycle.closed => ClientLifecycle.closed,
    };
  });

  /// Closes this client and cooperatively cancels outstanding operations.
  Future<void> close() => _call(() => wire.bridgeClientClose(client: _bridge));

  /// Adds [provider] to this client, with optional [config] overrides.
  Future<void> registerProvider(
    ProviderRegistration provider, {
    ProviderConfig? config,
  }) => _call(() {
    final wireConfig = config?._toWire();
    return switch (provider) {
      FoodProvider() => wire.bridgeClientRegisterProvider(
        client: _bridge,
        id: provider.id,
        capabilitiesJson: jsonEncode(
          ModelCodec.encodeProviderCapabilities(provider.capabilities),
        ),
        config: wireConfig,
        callback: (request, cancellation) =>
            _invokeProvider(provider, request, cancellation),
      ),
      NativeFoodProvider() => wire.bridgeClientRegisterNativeProvider(
        client: _bridge,
        id: provider.id,
        libraryPath: provider._libraryPath,
        configurationJson: provider._configurationJson,
        config: wireConfig,
      ),
      WebFoodProvider() => wire.bridgeClientRegisterWebProvider(
        client: _bridge,
        id: provider.id,
        configurationJson: provider._configurationJson,
        config: wireConfig,
      ),
    };
  });

  /// Removes the provider registered under [id].
  Future<void> removeProvider(String id) =>
      _call(() => wire.bridgeClientRemoveProvider(client: _bridge, id: id));

  /// Enables the provider registered under [id].
  Future<void> enableProvider(String id) =>
      _call(() => wire.bridgeClientEnableProvider(client: _bridge, id: id));

  /// Disables the provider registered under [id] without removing it.
  Future<void> disableProvider(String id) =>
      _call(() => wire.bridgeClientDisableProvider(client: _bridge, id: id));

  /// Sets the priority of the provider registered under [id].
  Future<void> setProviderPriority(String id, int priority) => _call(
    () => wire.bridgeClientSetProviderPriority(
      client: _bridge,
      id: id,
      priority: _i32(priority, 'priority'),
    ),
  );

  /// Returns the provider registered under [id], or null when absent.
  Future<ProviderInfo?> getProvider(String id) => _call(() async {
    final info = await wire.bridgeClientGetProvider(client: _bridge, id: id);
    return info == null ? null : _providerInfo(info);
  });

  /// The providers registered with this client.
  Future<List<ProviderInfo>> get providers => _call(() async {
    final providers = await wire.bridgeClientProviders(client: _bridge);
    return List.unmodifiable(providers.map(_providerInfo));
  });

  /// Removes all cached responses.
  Future<void> clearCache() =>
      _call(() => wire.bridgeClientClearCache(client: _bridge));

  /// Searches the registered providers for [query].
  ///
  /// Inspect [SearchResult.providerResults] for source-specific failures.
  Future<SearchResult> search(
    String query, {
    QueryOptions? options,
    CancellationToken? cancellation,
  }) => _withCancellation(
    cancellation,
    (token) => _call(() async {
      final result = await wire.bridgeSearch(
        client: _bridge,
        query: query,
        optionsJson: _optionsJson(options),
        cancellation: token._bridge,
      );
      return _searchResult(result, cancellation);
    }),
  );

  /// Looks up a product by its GTIN, EAN or UPC [barcode].
  Future<LookupResult> getByBarcode(
    String barcode, {
    QueryOptions? options,
    CancellationToken? cancellation,
  }) => _withCancellation(
    cancellation,
    (token) => _call(() async {
      final result = await wire.bridgeGetByBarcode(
        client: _bridge,
        barcode: barcode,
        optionsJson: _optionsJson(options),
        cancellation: token._bridge,
      );
      return ModelCodec.decodeLookupResult(_object(result.json));
    }),
  );

  /// Looks up a record by its [id] within one [provider].
  Future<LookupResult> getById(
    String id, {
    required String provider,
    QueryOptions? options,
    CancellationToken? cancellation,
  }) => _withCancellation(
    cancellation,
    (token) => _call(() async {
      final result = await wire.bridgeGetById(
        client: _bridge,
        providerId: provider,
        externalId: id,
        optionsJson: _optionsJson(options),
        cancellation: token._bridge,
      );
      return ModelCodec.decodeLookupResult(_object(result.json));
    }),
  );

  /// Looks up several records by their [ids] within one [provider].
  Future<BatchResult> getBatch(
    Iterable<String> ids, {
    required String provider,
    QueryOptions? options,
    CancellationToken? cancellation,
  }) => _withCancellation(
    cancellation,
    (token) => _call(() async {
      final result = await wire.bridgeGetBatch(
        client: _bridge,
        providerId: provider,
        externalIds: List.of(ids),
        optionsJson: _optionsJson(options),
        cancellation: token._bridge,
      );
      return ModelCodec.decodeBatchResult(_object(result.json));
    }),
  );

  static Future<T> _withCancellation<T>(
    CancellationToken? supplied,
    Future<T> Function(CancellationToken token) run,
  ) async {
    if (supplied != null) return run(supplied);
    final ephemeral = CancellationToken._();
    try {
      return await run(ephemeral);
    } finally {
      ephemeral._dispose();
    }
  }

  static SearchResult _searchResult(
    wire.BridgePageResult result,
    CancellationToken? defaultToken,
  ) {
    final json = _object(result.data.json);
    final page = result.page;
    if (json['has_next_page'] == false) {
      page.dispose();
      return ModelCodec.decodeSearchResult(json);
    }
    return ModelCodec.decodeSearchResult(
      json,
      nextPage: _continuation(page, defaultToken),
    );
  }

  static Future<SearchResult?> Function(RequestCancellation? cancellation)
  _continuation(wire.BridgeSearchPage page, CancellationToken? defaultToken) =>
      (RequestCancellation? cancellation) {
        if (cancellation != null && cancellation is! CancellationToken) {
          throw ArgumentError.value(
            cancellation,
            'cancellation',
            'Expected a CancellationToken created by OpenFoodClient.',
          );
        }
        final effective = (cancellation as CancellationToken?) ?? defaultToken;
        return _withCancellation(
          effective,
          (token) => _call(() async {
            final next = await wire.bridgeNextPage(
              page: page,
              cancellation: token._bridge,
            );
            if (next == null) {
              page.dispose();
              return null;
            }
            return _searchResult(next, effective);
          }),
        );
      };

  /// Converts between compatible units using the SDK conversion rules.
  double convertUnit(double amount, {required Unit from, required Unit to}) =>
      _callSync(
        () => wire.bridgeConvertUnit(
          amount: amount,
          source: from.code,
          target: to.code,
        ),
      );

  /// Scales nutrition to an amount compatible with an available reference set.
  NutritionSet calculateNutrition(
    Nutrition nutrition,
    double amount,
    Unit unit,
  ) => _callSync(
    () => ModelCodec.decodeNutritionSet(
      _object(
        wire.bridgeCalculateNutrition(
          nutritionJson: jsonEncode(ModelCodec.encodeNutrition(nutrition)),
          amount: amount,
          unit: unit.code,
        ),
      ),
    ),
  );
}

/// Validates canonical food JSON through the shared SDK model.
Future<Food> normalizeFoodJson(String json, {String? nativeLibraryPath}) async {
  await _initializeBridge(nativeLibraryPath);
  return _callSync(
    () => Food.fromJson(_object(wire.bridgeFoodJson(json: json))),
  );
}

/// Converts between compatible units using the shared SDK conversion rules.
Future<double> convertUnit(
  double amount, {
  required Unit from,
  required Unit to,
  String? nativeLibraryPath,
}) async {
  await _initializeBridge(nativeLibraryPath);
  return _callSync(
    () => wire.bridgeConvertUnit(
      amount: amount,
      source: from.code,
      target: to.code,
    ),
  );
}

/// Scales nutrition to an amount compatible with an available reference set.
Future<NutritionSet> calculateNutrition(
  Nutrition nutrition,
  double amount,
  Unit unit, {
  String? nativeLibraryPath,
}) async {
  await _initializeBridge(nativeLibraryPath);
  return _callSync(
    () => ModelCodec.decodeNutritionSet(
      _object(
        wire.bridgeCalculateNutrition(
          nutritionJson: jsonEncode(ModelCodec.encodeNutrition(nutrition)),
          amount: amount,
          unit: unit.code,
        ),
      ),
    ),
  );
}

Map<String, Object?> _object(String json) =>
    jsonDecode(json) as Map<String, Object?>;

String? _optionsJson(QueryOptions? options) =>
    options == null ? null : jsonEncode(ModelCodec.encodeQueryOptions(options));

T _callSync<T>(T Function() action) {
  try {
    return action();
  } on wire.BridgeError catch (error) {
    throw _sdkError(error);
  }
}

Future<T> _call<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on wire.BridgeError catch (error) {
    throw _sdkError(error);
  }
}

String _snakeCase(String value) => value.replaceAllMapped(
  RegExp(r'[A-Z]'),
  (match) => '_${match[0]!.toLowerCase()}',
);

SdkError _sdkError(wire.BridgeError error) => ModelCodec.decodeSdkError({
  'code': _snakeCase(error.code.name),
  'details': {
    'http_status': error.httpStatus,
    'retry_after_millis': error.retryAfterMillis?.toString(),
    'invalid_request': error.invalidRequest,
  },
});

ProviderInfo _providerInfo(wire.BridgeProviderInfo info) =>
    ModelCodec.decodeProviderInfo({
      'id': info.id,
      'enabled': info.enabled,
      'priority': info.priority,
      'capabilities': _object(info.capabilitiesJson),
      'status': _snakeCase(info.status.name),
    });
