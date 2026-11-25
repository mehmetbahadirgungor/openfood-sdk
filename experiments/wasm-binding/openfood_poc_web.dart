import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_web.dart'
    show ExternalLibrary;

import 'src/rust/frb_generated.dart';

export 'src/rust/api/poc_registry.dart';
export 'src/rust/api/simple.dart';

/// Connect to the WASM instance initialized by the external web bootstrap.
Future<void> initializeOpenFood() =>
    RustLib.init(externalLibrary: const ExternalLibrary(debugInfo: 'OpenFood Web'));
