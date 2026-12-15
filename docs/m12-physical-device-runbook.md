# M12.2 Physical Hardware Validation Runbook (Android ARM64 & iPhone)

This runbook contains the exact, copy-pasteable maintainer commands required to close the final two hardware-dependent M12.2 gates on accepted production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` (source-equivalent to sealed Android archive `889102a62f838f32af3b6c6c3d2f483ca69e2be6`).

All preparation, ABI verification, 16 KiB ELF alignment, debug/release APK assembly, XCFramework assembly, and provenance tooling are already complete and locally verified. Only execution on physical devices remains.

---

## Part 1 — Physical Android ARM64 Device

### Prerequisites

- A physical `arm64-v8a` Android phone or tablet (USB Debugging enabled, unlocked, connected over USB; **emulators are automatically rejected** by `scripts/test/m12-physical-android.sh`).
- `ANDROID_HOME` configured with `platform-tools/adb` and `build-tools/36.0.0`.
- Clean working tree on `main` (`git status --porcelain` empty).
- Verified durable Android stage directory: `m12-evidence-archive/sealed/m12-android-889102a`.

### Exact Execution Commands

```bash
# 1. Confirm exactly one physical arm64-v8a device is attached
"$ANDROID_HOME/platform-tools/adb" devices -l

# 2. Execute all 4 JVM Android consumer APKs (core, off, usda, both),
#    install & launch the Flutter ARM64 release Pantry APK, and seal sanitized evidence
#    against candidate b75a98ca416cdd6f2a08734ccca20b966de5b7c2 (main ancestry).
bash scripts/test/m12-physical-android.sh \
  m12-evidence-archive/sealed/m12-android-889102a \
  target/m12-physical-android-evidence \
  b75a98ca416cdd6f2a08734ccca20b966de5b7c2
```

### Interactive Hardware Checklist (Prompted by Script)

1. Confirm the Flutter Release Pantry app cold-launches cleanly on the physical device (no crash or missing native symbol).
2. Confirm local Pantry search, item details, and nutrition summary render accurately.
3. Force-stop the app, enable **Airplane Mode**, relaunch, and confirm offline Pantry startup succeeds.
4. Type `PASS` when prompted to seal `target/m12-physical-android-evidence/M12-PROVENANCE.json` (device serial is automatically redacted; `serial_redacted=true`).

### Preserve Sealed Evidence

```bash
python3 scripts/package/m12-preserve-evidence.py preserve-sealed \
  --name m12-physical-android-arm64 \
  target/m12-physical-android-evidence
python3 scripts/package/m12-preserve-evidence.py verify
```

---

## Part 2 — Physical iPhone (Signed Release iOS App + Physical iOS Safari)

### Prerequisites

- A macOS host with Xcode 16+ (or Xcode 26.6), Flutter 3.47+, and an Apple Developer signing identity / provisioning profile (free personal team is sufficient for physical device development signing).
- A physical `arm64` iPhone connected via USB (Developer Mode enabled on iOS).
- Clean working tree on `main` (`git status --porcelain` empty).
- Verified Apple ARM64 SwiftPM XCFramework stage (`m12-evidence-archive/sealed/m12-macos-arm64-49505385199`) and Flutter iOS Simulator stage (`m12-evidence-archive/sealed/m12-ios-simulator-arm64-49482966072`); `scripts/test/m12-flutter-ios.sh device` builds the `aarch64-apple-ios` static bridge fresh for physical device deployment.

### Step A — Build Signed Release `Runner.app` for Physical iOS Device

```bash
# 1. Create the output directory and build the unsigned iOS arm64 Flutter Release Pantry bundle on macOS
#    (reusing the verified candidate sources; links libopenfood_dart_bridge.a for arm64 iOS)
mkdir -p target/m12-ios-device-stage
bash scripts/test/m12-flutter-ios.sh device target/m12-ios-device-stage

# 2. Open the generated Runner workspace in Xcode, select your Team / Signing Certificate
#    and connected physical iPhone target, then build & run Release configuration on the device.
open target/m12-ios-device-stage/ios-work/consumer/ios/Runner.xcworkspace
```

Alternatively, archive/build signed Release via `xcodebuild` with your local `DEVELOPMENT_TEAM`:

```bash
xcodebuild -workspace target/m12-ios-device-stage/ios-work/consumer/ios/Runner.xcworkspace \
  -scheme Runner \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  DEVELOPMENT_TEAM="<YOUR_TEAM_ID>" \
  CODE_SIGN_STYLE=Automatic \
  BUILD_DIR="$PWD/target/m12-ios-device-signed" \
  build
```

### Step B — Execute Physical iPhone & iOS Safari Checks

On the connected physical iPhone:

1. **Signed Release Pantry App:**
   - Confirm cold launch succeeds cleanly.
   - Confirm local Pantry search, item details, and nutrition summary succeed.
   - Force-quit, enable **Airplane Mode**, relaunch, and confirm offline startup succeeds.
2. **Physical iOS Safari (once public HTTPS staging from `docs/m12-public-https-staging.md` is live):**
   - Open the public HTTPS staging URL in Safari on the physical iPhone.
   - Confirm both JavaScript/TypeScript and Dart WebAssembly staging checks report `PASS` with `crossOriginIsolated: true` and zero CSP errors.
   - Confirm excluded second-origin requests fail closed (HTTP `403`).

### Step C — Verify Binary Signatures & Seal Sanitized Evidence

```bash
bash scripts/test/m12-physical-ios-verify.sh \
  target/m12-ios-device-signed/Release-iphoneos/Runner.app \
  target/m12-physical-ios-evidence \
  b75a98ca416cdd6f2a08734ccca20b966de5b7c2
```

The script automatically:
- Verifies `codesign --verify --deep --strict` without recording private signing identities or UDIDs (`udid_and_signing_identity_redacted=true`).
- Verifies `arm64` + `platform IOS` (rejecting simulator binaries) via `lipo` and `vtool`.
- Verifies exported OpenFood Dart bridge symbols (`static-linked-in-runner` or dynamic framework).
- Seals `target/m12-physical-ios-evidence/M12-PROVENANCE.json` and `M12-SHA256SUMS`.

### Preserve Sealed Evidence

```bash
python3 scripts/package/m12-preserve-evidence.py preserve-sealed \
  --name m12-physical-ios-arm64 \
  target/m12-physical-ios-evidence
python3 scripts/package/m12-preserve-evidence.py verify
```

---

## Privacy Safeguards

Neither helper script records device serial numbers, iPhone UDIDs, Apple Team IDs, signing certificate CNs, provisioning profiles, or API keys in sealed logs or provenance files. Before committing ledger updates, run `gitleaks git --redact --log-opts="--all"` and `python3 scripts/package/m12-preserve-evidence.py verify`.
