# OpenFood Pantry

A standalone Linux Flutter consumer of the production OpenFood Dart package.
The app uses an offline Dart provider with synthetic food records and needs no
account or credentials. Search for `oats`, view the next page, or look up
`PAN-001` by record ID. The example provider waits briefly so you can try
cancelling an in-flight request. The screen closes its SDK client on disposal.

## Run on Linux

The app declares Flutter 3.47 and Dart 3.13 as minimums. Linux validation used
Flutter 3.50.0-0.3.pre. From the repository root, build the native bridge and
run the app with its absolute library path.

```sh
cargo build --locked -p openfood-dart-bridge
export OPENFOOD_DART_LIBRARY="$PWD/target/debug/libopenfood_dart_bridge.so"
cd examples/flutter
flutter pub get
flutter run -d linux --dart-define=OPENFOOD_DART_LIBRARY="$OPENFOOD_DART_LIBRARY"
```

The app depends on `../../packages/dart/openfood` through its own pubspec.
The local checkout builds the bridge with Cargo. Prebuilt distribution and
physical Android and iOS runs are separate validation steps.

## Verify

With the library path set as above, run these commands from `examples/flutter`.

```sh
flutter analyze
flutter test
flutter build linux --debug --dart-define=OPENFOOD_DART_LIBRARY="$OPENFOOD_DART_LIBRARY"
```

The widget tests use the production bridge for search, pagination, ID lookup,
request cancellation, and client disposal. Without the library environment
variable, they run the startup-error test and skip the native cases. Use
`flutter pub get --offline` when the Flutter and Dart dependencies are cached.
