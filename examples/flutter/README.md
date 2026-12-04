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

## Run on Web

Build the browser core assets described in the [Dart SDK guide](../../packages/dart/openfood/README.md)
and stage them in `web/pkg/` beside the core bootstrap. Run
`flutter build web --release --no-web-resources-cdn` and serve `build/web/`.
The same pantry screen uses its offline provider in the browser.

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

From the repository root, `bash scripts/test/dart-packages.sh --flutter`
uses the downloaded prebuilt SDK and provider archives in a disposable copy of
this app. It runs the widget tests, builds the Linux and Web releases, and
opens the Web app in Chromium. Set `FIREFOX_BIN` to exercise Firefox as well.
