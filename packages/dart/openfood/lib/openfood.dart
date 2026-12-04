/// The OpenFood SDK for Dart and Flutter.
library;

import 'dart:async';
import 'dart:convert';

import 'src/generated/api.dart' as wire;
import 'src/generated/frb_generated.dart' show RustLib;
import 'src/library_native.dart'
    if (dart.library.js_interop) 'src/library_web.dart';
import 'src/models.dart';

export 'src/models.dart' hide ModelCodec;

part 'src/client.dart';
part 'src/configuration.dart';
part 'src/providers.dart';
part 'src/ranking.dart';
