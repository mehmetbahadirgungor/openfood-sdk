import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart'
    show ExternalLibrary;

import 'src/rust/api/comparison.dart';
import 'src/rust/frb_generated.dart';

const warmups = 5;
const batches = 30;
const processOps = 50;
const sequentialOps = 20;

int rssBytes() {
  for (final line in File('/proc/self/status').readAsLinesSync()) {
    if (line.startsWith('VmRSS:')) {
      return int.parse(line.split(RegExp(r'\s+'))[1]) * 1024;
    }
  }
  return 0;
}

int cpuNs() {
  final stat = File('/proc/self/stat').readAsStringSync();
  final fields = stat
      .substring(stat.lastIndexOf(')') + 2)
      .trim()
      .split(RegExp(r'\s+'));
  const ticksPerSecond = 100;
  return ((int.parse(fields[11]) + int.parse(fields[12])) * 1000000000) ~/
      ticksPerSecond;
}

num quantile(List<num> values, double fraction) {
  final ordered = [...values]..sort();
  if (ordered.length == 1) return ordered.single;
  final position = (ordered.length - 1) * fraction;
  final lower = position.floor();
  final upper = (lower + 1).clamp(0, ordered.length - 1);
  return ordered[lower] * (1 - (position - lower)) +
      ordered[upper] * (position - lower);
}

bool deepEquals(Object? left, Object? right) {
  if (left is num && right is num) return left == right;
  if (left is List && right is List) {
    return left.length == right.length &&
        List.generate(
          left.length,
          (index) => deepEquals(left[index], right[index]),
        ).every((v) => v);
  }
  if (left is Map && right is Map) {
    if (left.length != right.length ||
        !left.keys.toSet().containsAll(right.keys))
      return false;
    return left.keys.every((key) => deepEquals(left[key], right[key]));
  }
  return left == right;
}

Future<void> main() async {
  final fixtureDir = Platform.environment['FIXTURES_DIR']!;
  final offJson = File('$fixtureDir/off-apple.json').readAsStringSync();
  final usdaJson = File('$fixtureDir/usda-apple.json').readAsStringSync();
  final expected =
      (jsonDecode(File('$fixtureDir/expected-apple.json').readAsStringSync())
              as Map<String, dynamic>)['groups']
          as List;
  final expectedOffUsda = expected
      .where((group) => (group as Map)['gtin'] != null)
      .toList();
  final initTimer = Stopwatch()..start();
  await RustLib.init(
    externalLibrary: ExternalLibrary.open(
      Platform.environment['OPENFOOD_RUST_LIB']!,
    ),
  );
  final client = clientNew(
    baseUrl: Platform.environment['BASE_URL']!,
    timeoutMs: 3000,
    cacheTtlMs: 0,
    cacheCapacity: 128,
  );
  initTimer.stop();
  final initialized = {
    'import_ns': 0,
    'client_init_ns': initTimer.elapsedMicroseconds * 1000,
    'total_init_ns': initTimer.elapsedMicroseconds * 1000,
    'idle_rss_bytes': rssBytes(),
  };
  stdout.writeln(jsonEncode({'type': 'ready', ...initialized}));
  if (stdin.readLineSync() == null)
    throw StateError('benchmark controller closed before start');

  final processNs = <int>[];
  final processBatchNs = <int>[];
  final endToEndNs = <int>[];
  final endToEndBatchNs = <int>[];
  final concurrentSamples = <String, List<Map<String, int>>>{};
  final cpu = <String, int>{};

  void processFixtureDocuments() {
    final groups = jsonDecode(
      processDocuments(offJson: offJson, usdaJson: usdaJson),
    );
    if (!deepEquals(groups, expectedOffUsda)) {
      throw StateError('processing-only output differs from golden fixture');
    }
  }

  for (var index = 0; index < warmups; index++) {
    processFixtureDocuments();
  }
  var beforeCpu = cpuNs();
  for (var batch = 0; batch < batches; batch++) {
    final batchTimer = Stopwatch()..start();
    for (var index = 0; index < processOps; index++) {
      final timer = Stopwatch()..start();
      processFixtureDocuments();
      processNs.add(timer.elapsedMicroseconds * 1000);
    }
    processBatchNs.add(
      batchTimer.elapsedMicroseconds * 1000,
    );
  }
  cpu['processing_ns'] = cpuNs() - beforeCpu;

  Future<void> search(String query) async {
    final encoded = await clientSearch(
      client: client,
      query: query,
      providerIds: ['off', 'usda'],
      useCache: false,
      timeoutMs: 3000,
      cancellation: cancellationNew(),
    );
    final result = jsonDecode(encoded) as Map<String, dynamic>;
    if (!deepEquals(result['groups'], expectedOffUsda)) {
      throw StateError('HTTP search output differs from golden fixture');
    }
  }

  for (var index = 0; index < warmups; index++) {
    await search('bench-a-warm-$index');
  }
  beforeCpu = cpuNs();
  for (var batch = 0; batch < batches; batch++) {
    final batchTimer = Stopwatch()..start();
    for (var index = 0; index < sequentialOps; index++) {
      final timer = Stopwatch()..start();
      await search('bench-a-seq-$index');
      endToEndNs.add(timer.elapsedMicroseconds * 1000);
    }
    endToEndBatchNs.add(
      batchTimer.elapsedMicroseconds * 1000,
    );
  }
  cpu['end_to_end_ns'] = cpuNs() - beforeCpu;

  for (final concurrency in [8, 32]) {
    final operations = concurrency;
    final samples = <Map<String, int>>[];
    for (var warmup = 0; warmup < warmups; warmup++) {
      await Future.wait(
        List.generate(
          operations,
          (index) => search('bench-a-c$concurrency-$index'),
        ),
      );
    }
    beforeCpu = cpuNs();
    for (var batch = 0; batch < batches; batch++) {
      final timer = Stopwatch()..start();
      await Future.wait(
        List.generate(
          operations,
          (index) => search('bench-a-c$concurrency-$index'),
        ),
      );
      samples.add({
        'wall_ns': timer.elapsedMicroseconds * 1000,
        'operations': operations,
      });
    }
    cpu['c${concurrency}_ns'] = cpuNs() - beforeCpu;
    concurrentSamples['$concurrency'] = samples;
  }

  RustLib.dispose();
  final allSamples = <String, dynamic>{
    'process_ns': processNs,
    'process_batch_ns': processBatchNs,
    'end_to_end_ns': endToEndNs,
    'end_to_end_batch_ns': endToEndBatchNs,
    'concurrency': concurrentSamples,
  };
  final latency = {
    'process_median': quantile(processNs, 0.50),
    'process_p95': quantile(processNs, 0.95),
    'process_p99': quantile(processNs, 0.99),
    'end_to_end_median': quantile(endToEndNs, 0.50),
    'end_to_end_p95': quantile(endToEndNs, 0.95),
    'end_to_end_p99': quantile(endToEndNs, 0.99),
  };
  stdout.writeln(
    jsonEncode({
      'type': 'result',
      'architecture': 'a',
      'language': 'dart',
      'initialized': initialized,
      'samples': allSamples,
      'cpu_ns': cpu,
      'sample_counts': {
        'process_operations': processNs.length,
        'end_to_end_operations': endToEndNs.length,
        'concurrent_batches_per_level': batches,
        'warmup_batches': warmups,
      },
      'latency_summary_ns': latency,
    }),
  );
}
