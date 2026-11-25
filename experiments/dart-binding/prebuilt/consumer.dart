import 'dart:isolate';

import 'package:openfood_poc/openfood_poc.dart';
import 'package:poc_off/poc_off.dart' as off;
import 'package:poc_usda/poc_usda.dart' as usda;

void check(bool condition) {
  if (!condition) throw StateError('Dart package acceptance assertion failed');
}

Future<void> verifyClient() async {
  await OpenFoodClient.initialize();
  try {
    final first = await OpenFoodClient.create();
    final second = await OpenFoodClient.create();
    check(await first.register('off', off.search));
    check(await first.register('usda', usda.search));
    check(await second.register('off', off.search));
    final foods = await first.search('süt');
    check(foods.join(',') == 'off:süt,usda:süt');
    check(await first.remove('off'));
    check((await first.search('')).single == 'usda:');
    check((await second.search('')).single == 'off:');
  } finally {
    OpenFoodClient.shutdown();
  }
}

Future<void> main() async {
  await Future.wait([
    verifyClient(),
    for (var worker = 0; worker < 3; worker++) Isolate.run(verifyClient),
  ]).timeout(const Duration(seconds: 15));
  print('PASS Dart consumer installed extracted prebuilt core and provider archives');
  print('PASS native FRB provider callbacks in the main isolate and three worker isolates');
}
