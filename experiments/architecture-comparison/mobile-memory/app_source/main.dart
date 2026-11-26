import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'sdk_api.dart';
import 'sdk_adapter.dart';

const controlPort = 47861;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MemoryProbeApp());
  await MemoryController.instance.start();
}

class MemoryProbeApp extends StatelessWidget {
  const MemoryProbeApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Text(
              'OpenFood SDK memory probe',
              style: TextStyle(fontSize: 20),
            ),
          ),
        ),
      );
}

class MemoryController {
  MemoryController(this._sdk);

  static final instance = MemoryController(createMemorySdk());
  final MemorySdk _sdk;
  ServerSocket? _server;
  bool _initialized = false;
  bool _running = false;
  String _mode = 'idle';
  int _completedOperations = 0;
  int _errors = 0;
  int _querySequence = 0;
  Stopwatch? _workloadClock;

  Future<void> start() async {
    _server = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      controlPort,
      shared: true,
    );
    _server!.listen((socket) => unawaited(_handle(socket)));
  }

  Future<void> _handle(Socket socket) async {
    try {
      final requestLine = await socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 20));
      final request = jsonDecode(requestLine) as Map<String, dynamic>;
      final response = await _dispatch(request);
      socket.write(jsonEncode(response));
      socket.write('\n');
      await socket.flush();
    } catch (error) {
      socket.write(jsonEncode({'ok': false, 'error': error.toString()}));
      socket.write('\n');
      await socket.flush();
    } finally {
      socket.destroy();
    }
  }

  Future<Map<String, dynamic>> _dispatch(Map<String, dynamic> request) async {
    switch (request['action']) {
      case 'status':
      case 'snapshot':
        return {
          'ok': true,
          'initialized': _initialized,
          'available': _sdk.available,
          'running': _running,
          'mode': _mode,
          'completedOperations': _completedOperations,
          'errors': _errors,
          'elapsedMs': _workloadClock?.elapsedMilliseconds ?? 0,
          'threads': await _threadCount(),
        };
      case 'initialize':
        if (_initialized) throw StateError('SDK already initialized');
        if (_sdk.available) {
          await _sdk.initialize(request['baseUrl'] as String);
        }
        _initialized = true;
        return {'ok': true, 'available': _sdk.available};
      case 'startWorkload':
        if (!_initialized) throw StateError('SDK initialization phase not run');
        if (_running) throw StateError('A workload is already active');
        final durationMs = request['durationMs'] as int;
        final concurrency = request['concurrency'] as int;
        final mode = request['mode'] as String;
        _mode = mode;
        _completedOperations = 0;
        _errors = 0;
        _running = true;
        _workloadClock = Stopwatch()..start();
        unawaited(_runWorkload(mode, durationMs, concurrency));
        return {'ok': true, 'started': true};
      case 'dispose':
        if (_running) throw StateError('Cannot dispose during a workload');
        _sdk.dispose();
        _initialized = false;
        _mode = 'disposed';
        return {'ok': true};
      default:
        throw StateError('Unknown action: ${request['action']}');
    }
  }

  Future<void> _runWorkload(
    String mode,
    int durationMs,
    int concurrency,
  ) async {
    if (!_sdk.available) {
      await Future<void>.delayed(Duration(milliseconds: durationMs));
      _running = false;
      return;
    }
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < durationMs) {
      final first = _querySequence;
      _querySequence += concurrency;
      final useCache = mode != 'concurrent';
      final jobs = List<Future<void>>.generate(concurrency, (index) {
        final query = switch (mode) {
          'sequential' => 'mobile-food-${(first + index) % 12}',
          'concurrent' => 'mobile-concurrent',
          _ => 'mobile-sustained-${first + index}',
        };
        return _runOne(query, useCache);
      });
      await Future.wait(jobs);
      _completedOperations += concurrency;
      final pauseMs = switch (mode) {
        'sequential' => 350,
        'concurrent' => 100,
        _ => 250,
      };
      await Future<void>.delayed(Duration(milliseconds: pauseMs));
    }
    _running = false;
  }

  Future<void> _runOne(String query, bool useCache) async {
    try {
      await _sdk.search(query, useCache: useCache);
    } catch (_) {
      _errors++;
    }
  }

  Future<int?> _threadCount() async {
    try {
      final status = await File('/proc/self/status').readAsString();
      final line = status
          .split('\n')
          .firstWhere((entry) => entry.startsWith('Threads:'), orElse: () => '');
      return line.isEmpty ? null : int.tryParse(line.split(RegExp(r'\s+')).last);
    } catch (_) {
      return null;
    }
  }
}
