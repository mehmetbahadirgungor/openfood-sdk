import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:openfood/openfood.dart';

import 'pantry_provider.dart';

void main() {
  const libraryPath = String.fromEnvironment('OPENFOOD_DART_LIBRARY');
  runApp(
    PantryApp(
      openClient: () => OpenFoodClient.create(
        nativeLibraryPath: libraryPath.isEmpty ? null : libraryPath,
        providers: const [PantryProvider()],
      ),
    ),
  );
}

/// Owns one OpenFood client for the lifetime of the pantry screen.
class PantryApp extends StatelessWidget {
  const PantryApp({required this.openClient, super.key});

  final Future<OpenFoodClient> Function() openClient;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'OpenFood Pantry',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF32614D)),
    ),
    home: _PantryScreen(openClient: openClient),
  );
}

enum _LookupMode { search, recordId }

class _PantryScreen extends StatefulWidget {
  const _PantryScreen({required this.openClient});

  final Future<OpenFoodClient> Function() openClient;

  @override
  State<_PantryScreen> createState() => _PantryScreenState();
}

class _PantryScreenState extends State<_PantryScreen> {
  final _input = TextEditingController(text: 'oats');
  OpenFoodClient? _client;
  CancellationToken? _activeRequest;
  CancellationToken? _searchCancellation;
  _Results? _results;
  _LookupMode _mode = _LookupMode.search;
  String? _status;

  bool get _busy => _activeRequest != null;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      final client = await widget.openClient();
      if (!mounted) {
        await client.close();
        return;
      }
      setState(() => _client = client);
    } catch (_) {
      if (mounted) {
        setState(() => _status = 'Could not open the OpenFood library.');
      }
    }
  }

  @override
  void dispose() {
    _activeRequest?.cancel();
    final client = _client;
    if (client != null) unawaited(client.close());
    _input.dispose();
    super.dispose();
  }

  void _selectMode(Set<_LookupMode> selection) {
    final mode = selection.single;
    if (mode == _mode) return;
    setState(() {
      _mode = mode;
      _input.text = mode == _LookupMode.search ? 'oats' : 'PAN-001';
      _results = null;
      _searchCancellation = null;
      _status = null;
    });
  }

  Future<void> _submit() async {
    final client = _client;
    if (client == null || _busy) return;
    final input = _input.text.trim();
    if (input.isEmpty) {
      setState(() => _status = 'Enter a food name or record ID.');
      return;
    }
    final cancellation = client.cancellationToken();
    _searchCancellation = _mode == _LookupMode.search ? cancellation : null;
    await _run(cancellation, () async {
      if (_mode == _LookupMode.search) {
        final page = await client.search(
          input,
          options: QueryOptions(
            profile: DataProfile.nutrition,
            pageSize: 1,
            deduplicate: false,
          ),
          cancellation: cancellation,
        );
        return _Results.search(page);
      }
      final lookup = await client.getById(
        input,
        provider: PantryProvider.providerId,
        options: QueryOptions(profile: DataProfile.nutrition),
        cancellation: cancellation,
      );
      return _Results.lookup(lookup);
    });
  }

  Future<void> _nextPage() async {
    final page = _results?.page;
    final cancellation = _searchCancellation;
    if (page == null || cancellation == null || _busy) return;
    await _run(cancellation, () async {
      final next = await page.nextPage();
      return next == null ? null : _Results.search(next);
    }, keepResults: true);
  }

  Future<void> _run(
    CancellationToken cancellation,
    Future<_Results?> Function() request, {
    bool keepResults = false,
  }) async {
    setState(() {
      _activeRequest = cancellation;
      if (!keepResults) _results = null;
      _status = null;
    });
    try {
      final results = await request();
      if (mounted) {
        setState(() {
          if (results != null) {
            _results = results;
          } else {
            _searchCancellation = null;
            _status = 'No more results.';
          }
        });
      }
    } on SdkError catch (error) {
      if (mounted) {
        setState(
          () => _status = switch (error.code) {
            ErrorCode.cancelled => 'Request cancelled.',
            ErrorCode.timeout => 'The request timed out.',
            _ => 'Request failed (${error.code.value}).',
          },
        );
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not read the food records.');
    } finally {
      if (mounted) setState(() => _activeRequest = null);
    }
  }

  void _cancel() {
    final active = _activeRequest;
    if (active == null) return;
    if (identical(active, _searchCancellation)) _searchCancellation = null;
    active.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final results = _results;
    final canSearch = _client != null && !_busy;
    final isSearch = _mode == _LookupMode.search;
    return Scaffold(
      appBar: AppBar(
        leading: const Icon(Icons.eco_outlined),
        title: const Text('OpenFood Pantry'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 704),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
              children: [
                Text('Find a food', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 8),
                const Text(
                  'Explore synthetic food records from an offline provider.',
                ),
                const SizedBox(height: 24),
                Align(
                  alignment: Alignment.centerLeft,
                  child: SegmentedButton<_LookupMode>(
                    segments: const [
                      ButtonSegment(
                        value: _LookupMode.search,
                        label: Text('By name'),
                        icon: Icon(Icons.search),
                      ),
                      ButtonSegment(
                        value: _LookupMode.recordId,
                        label: Text('By record ID'),
                        icon: Icon(Icons.tag),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: canSearch ? _selectMode : null,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _input,
                  enabled: canSearch,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: isSearch ? 'Food name' : 'Record ID',
                    hintText: isSearch ? 'oats' : 'PAN-001',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: canSearch ? _submit : null,
                      child: Text(isSearch ? 'Search' : 'Look up'),
                    ),
                    if (_busy)
                      OutlinedButton(
                        onPressed: _cancel,
                        child: const Text('Cancel'),
                      ),
                  ],
                ),
                if (_busy || (_client == null && _status == null)) ...[
                  const SizedBox(height: 20),
                  LinearProgressIndicator(
                    semanticsLabel: _busy
                        ? 'Loading food records'
                        : 'Opening OpenFood',
                  ),
                ],
                if (_status case final status?) ...[
                  const SizedBox(height: 16),
                  Semantics(liveRegion: true, child: Text(status)),
                ],
                if (results != null) ...[
                  const SizedBox(height: 28),
                  _ResultList(
                    results: results,
                    onNextPage: _searchCancellation != null && !_busy
                        ? _nextPage
                        : null,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Results {
  const _Results({
    required this.items,
    required this.providers,
    required this.isPartial,
    this.page,
  });

  _Results.search(SearchResult result)
    : this(
        items: result.items,
        providers: result.providerResults,
        isPartial: result.isPartial,
        page: result,
      );

  _Results.lookup(LookupResult result)
    : this(
        items: result.items,
        providers: result.providerResults,
        isPartial: result.isPartial,
      );

  final List<FoodGroup> items;
  final List<ProviderResult> providers;
  final bool isPartial;
  final SearchResult? page;
}

class _ResultList extends StatelessWidget {
  const _ResultList({required this.results, required this.onNextPage});

  final _Results results;
  final VoidCallback? onNextPage;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    final total = results.page?.totalCount;
    final count = total == BigInt.one ? '1 match' : '$total matches';
    final allFailed =
        results.providers.isNotEmpty &&
        results.providers.every(
          (provider) => provider.outcome is ProviderFailure,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Results', style: style.titleLarge),
        if (total != null) Text(count),
        if (results.isPartial)
          const Text('Some source results are incomplete.'),
        if (results.items.isEmpty)
          Text(
            allFailed ? 'No source returned a result.' : 'No matching foods.',
          ),
        const SizedBox(height: 8),
        for (final item in results.items) _FoodCard(food: item.primary),
        if (results.page?.hasNextPage ?? false)
          TextButton(onPressed: onNextPage, child: const Text('Next page')),
        const SizedBox(height: 16),
        Text('Sources', style: style.titleMedium),
        for (final source in results.providers)
          Text('${source.providerId} · ${_describeOutcome(source.outcome)}'),
      ],
    );
  }
}

String _describeOutcome(ProviderOutcome outcome) {
  final count = outcome.retrievedCount;
  final error = outcome.error;
  if (error == null) return '$count retrieved';
  if (count == null) return 'Failed (${error.code.value})';
  return '$count retrieved, partial (${error.code.value})';
}

class _FoodCard extends StatelessWidget {
  const _FoodCard({required this.food});

  final Food food;

  @override
  Widget build(BuildContext context) {
    final protein = food.nutrition?.per100g?.protein;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: const Icon(Icons.restaurant_outlined),
        title: Text(food.name),
        subtitle: Text(
          [
            food.identity.externalId,
            if (protein != null)
              '${protein.value} ${protein.unit} protein per 100 g',
          ].join('\n'),
        ),
        isThreeLine: protein != null,
      ),
    );
  }
}
