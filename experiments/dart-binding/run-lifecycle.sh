#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: bash run-lifecycle.sh /path/to/openfood_binding_poc" >&2
  exit 2
fi
cd "$1"
if [[ "$(uname -s)" != Linux ]] ||
   ! grep -q '^name: openfood_binding_poc$' pubspec.yaml ||
   [[ ! -f rust/src/api/poc_registry.rs ]]; then
  echo "Run experiment 02 successfully on the disposable Linux project first." >&2
  exit 2
fi

cat > lib/poc_lifecycle.dart <<'DART'
import 'dart:async';

import 'package:flutter/material.dart';
import 'src/rust/api/poc_registry.dart';
import 'src/rust/frb_generated.dart';

const limit = Duration(seconds: 10);

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> exerciseLifecycle() async {
  final registry = await pocRegistryCreate();
  final entered = Completer<void>();
  final release = Completer<void>();
  var oldCalls = 0;
  var newCalls = 0;
  Future<List<String>>? inFlight;
  try {
    check(await pocPackageRegister(
      registry: registry,
      id: 'test',
      callback: (query) async {
        oldCalls++;
        if (!entered.isCompleted) entered.complete();
        await release.future;
        return 'old:$query';
      },
    ).timeout(limit), 'Initial registration failed');

    check(!await pocPackageRegister(
      registry: registry,
      id: 'test',
      callback: (query) async => 'duplicate:$query',
    ).timeout(limit), 'Duplicate ID accepted');

    final pending = pocPackageSearch(registry: registry, query: 'apple').timeout(limit);
    inFlight = pending;
    await entered.future.timeout(limit);

    check(await pocPackageRemove(registry: registry, id: 'test').timeout(limit),
        'Removal during an active query failed');
    check(!await pocPackageRemove(registry: registry, id: 'test').timeout(limit),
        'Unknown provider removal unexpectedly succeeded');
    check((await pocPackageSearch(registry: registry, query: 'milk').timeout(limit)).isEmpty,
        'A new query invoked a removed provider');

    check(await pocPackageRegister(
      registry: registry,
      id: 'test',
      callback: (query) async {
        newCalls++;
        return 'new:$query';
      },
    ).timeout(limit), 'Re-registration failed');

    final replacement = await pocPackageSearch(registry: registry, query: 'rice').timeout(limit);
    check(replacement.join(',') == 'new:rice',
        'New query did not use replacement: $replacement');

    release.complete();
    final original = await pending;
    check(original.join(',') == 'old:apple',
        'In-flight query lost original provider: $original');
    check(oldCalls == 1 && newCalls == 1, 'Unexpected invocation count');

    check(await pocPackageRemove(registry: registry, id: 'test').timeout(limit), 'Final removal failed');
    check((await pocPackageSearch(registry: registry, query: 'rice').timeout(limit)).isEmpty,
        'Registry not empty');
  } finally {
    if (!release.isCompleted) release.complete();
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {
        // Preserve original failure.
      }
    }
    await pocPackageRemove(registry: registry, id: 'test').timeout(limit);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String result;
  try {
    await RustLib.init();
    await exerciseLifecycle();
    result = 'PASS POC-005A: in-flight removal and replacement';
  } catch (error, stack) {
    result = 'FAIL POC-005A: $error';
    debugPrintStack(stackTrace: stack);
  }
  debugPrint(result);
  runApp(MaterialApp(home: Scaffold(body: Center(child: Text(result)))));
}
DART

flutter run -d linux -t lib/poc_lifecycle.dart
