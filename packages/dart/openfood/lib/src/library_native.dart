import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

Future<ExternalLibrary?> loadOpenFoodLibrary(String? path) async =>
    path == null ? null : ExternalLibrary.open(path);
