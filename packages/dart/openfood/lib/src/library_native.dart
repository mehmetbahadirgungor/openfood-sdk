import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

ExternalLibrary openNativeLibrary(String path) => ExternalLibrary.open(path);
