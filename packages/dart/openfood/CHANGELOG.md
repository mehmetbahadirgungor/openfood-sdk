## 0.1.1

- Flutter apps now work without native setup on Android, iOS, macOS, Linux and Windows.
  Version 0.1.0 failed to load its native library in Flutter apps.
- **Changed:** compile command-line programs with `dart build cli` instead of
  `dart compile exe`, which Dart does not support for packages that bundle native
  libraries.
- Dart programs that registered a `FoodProvider` or ranker written in Dart now exit on
  their own.
- API documentation and a runnable example.

## 0.1.0

- Initial MVP release of the `openfood` Dart and Flutter SDK.
