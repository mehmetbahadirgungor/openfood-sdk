/// The OpenFood SDK for Dart and Flutter.
library;

import 'dart:convert';

import 'src/generated/api.dart' as wire;
import 'src/generated/frb_generated.dart' show RustLib;
import 'src/library_web.dart' if (dart.library.io) 'src/library_native.dart';
import 'src/models.dart';

export 'src/models.dart' hide ModelCodec;

part 'src/client.dart';
part 'src/configuration.dart';
part 'src/providers.dart';
