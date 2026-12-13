#!/usr/bin/env python3
"""Discover or create an available iOS simulator and print its UDID."""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import uuid
from collections.abc import Iterable
from typing import Any


def simctl_list() -> dict[str, Any]:
    result = subprocess.run(
        ["xcrun", "simctl", "list", "--json"],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "xcrun simctl list failed")
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise RuntimeError(f"xcrun simctl returned invalid JSON: {error}") from error


def is_available(item: dict[str, Any]) -> bool:
    if item.get("isAvailable") is False:
        return False
    availability = item.get("availability")
    if availability is not None and str(availability).strip("() ").lower() != "available":
        return False
    return not item.get("availabilityError")


def is_ios_runtime(runtime: dict[str, Any]) -> bool:
    platform = str(runtime.get("platform", "")).lower()
    identifier = str(runtime.get("identifier", ""))
    return platform.startswith("ios") or identifier.startswith(
        "com.apple.CoreSimulator.SimRuntime.iOS"
    )


def runtime_version(runtime: dict[str, Any]) -> tuple[int, ...]:
    value = runtime.get("version") or runtime.get("versionString") or runtime.get("name", "")
    parts = tuple(int(part) for part in re.findall(r"\d+", str(value)))
    return parts or (0,)


def version_string(value: Any) -> tuple[int, ...] | None:
    if value is None:
        return None
    parts = tuple(int(part) for part in re.findall(r"\d+", str(value)))
    return parts or None


def device_family(device_type: dict[str, Any]) -> str | None:
    family = device_type.get("productFamily")
    if family == "iPhone":
        return str(family)
    identifier = str(device_type.get("identifier", ""))
    if identifier.startswith("com.apple.CoreSimulator.SimDeviceType.iPhone-"):
        return "iPhone"
    return None


def type_supports_runtime(device_type: dict[str, Any], runtime: dict[str, Any]) -> bool:
    version = runtime_version(runtime)
    minimum = version_string(device_type.get("minRuntimeVersionString"))
    maximum = version_string(device_type.get("maxRuntimeVersionString"))
    if minimum is not None and version < minimum:
        return False
    if maximum is not None and version > maximum:
        return False
    return True


def iter_devices(data: dict[str, Any], runtime_ids: set[str]) -> Iterable[tuple[str, dict[str, Any]]]:
    for runtime_id, devices in data.get("devices", {}).items():
        if runtime_id not in runtime_ids:
            continue
        for device in devices:
            if is_available(device) and device.get("udid"):
                yield runtime_id, device


def find_device(
    data: dict[str, Any], udid: str, runtime_ids: set[str]
) -> tuple[str, dict[str, Any]] | None:
    for runtime_id, device in iter_devices(data, runtime_ids):
        if device.get("udid", "").lower() == udid.lower():
            return runtime_id, device
    return None


def device_family_for_existing(
    device: dict[str, Any], device_types: dict[str, dict[str, Any]]
) -> str | None:
    identifier = device.get("deviceTypeIdentifier")
    if identifier and identifier in device_types:
        return device_family(device_types[identifier])
    if identifier:
        if str(identifier).startswith("com.apple.CoreSimulator.SimDeviceType.iPhone-"):
            return "iPhone"
    name = str(device.get("name", "")).lower()
    if name.startswith("iphone "):
        return "iPhone"
    return None


def choose_existing(
    data: dict[str, Any],
    runtimes: dict[str, dict[str, Any]],
    device_types: dict[str, dict[str, Any]],
) -> tuple[str, dict[str, Any]] | None:
    candidates = [
        (runtime_id, device)
        for runtime_id, device in iter_devices(data, set(runtimes))
        if device_family_for_existing(device, device_types) == "iPhone"
        and device.get("state") in {None, "Booted", "Shutdown"}
    ]
    if not candidates:
        return None
    candidates.sort(
        key=lambda pair: (
            pair[1].get("state") != "Booted",
            tuple(-part for part in runtime_version(runtimes[pair[0]])),
            pair[1].get("udid", ""),
        )
    )
    return candidates[0]


def create_device(
    runtimes: dict[str, dict[str, Any]], device_types: dict[str, dict[str, Any]]
) -> str:
    families = {"iPhone": 0}
    create_errors: list[str] = []
    types = [
        item
        for item in device_types.values()
        if device_family(item) in families
    ]
    for runtime_id, runtime in sorted(
        runtimes.items(), key=lambda pair: runtime_version(pair[1]), reverse=True
    ):
        compatible_types = [
            item for item in types if type_supports_runtime(item, runtime)
        ]
        compatible_types.sort(
            key=lambda item: (
                families[device_family(item)],
                tuple(
                    -part
                    for part in (
                        version_string(item.get("minRuntimeVersionString")) or (0,)
                    )
                ),
                str(item.get("identifier", "")),
            )
        )
        for device_type in compatible_types:
            type_id = str(device_type.get("identifier", ""))
            if not type_id:
                continue
            name = f"OpenFoodPoc-{uuid.uuid4().hex[:8]}"
            result = subprocess.run(
                ["xcrun", "simctl", "create", name, type_id, runtime_id],
                capture_output=True,
                text=True,
                check=False,
            )
            output_lines = result.stdout.strip().splitlines()
            udid = output_lines[-1].strip() if output_lines else ""
            if result.returncode == 0 and udid:
                return udid
            detail = result.stderr.strip() or result.stdout.strip() or "simctl create failed"
            create_errors.append(f"{type_id} on {runtime_id}: {detail}")
    error_detail = "\n".join(create_errors[-4:])
    raise RuntimeError(
        "No compatible iOS simulator is available, and simctl could not create one "
        "from the installed iOS runtimes and device types."
        + (f" Recent errors:\n{error_detail}" if error_detail else "")
    )


def active_ios_simulator_sdk_version() -> tuple[int, ...] | None:
    result = subprocess.run(
        ["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        return None
    return version_string(result.stdout.strip())


def select() -> tuple[str, bool]:
    data = simctl_list()
    runtimes = {
        runtime["identifier"]: runtime
        for runtime in data.get("runtimes", [])
        if runtime.get("identifier") and is_ios_runtime(runtime) and is_available(runtime)
    }
    if not runtimes:
        raise RuntimeError("No available iOS simulator runtime is installed on this runner.")

    device_types = {
        item["identifier"]: item
        for item in data.get("devicetypes", [])
        if item.get("identifier")
    }
    requested = os.environ.get("POC_IOS_SIMULATOR_UDID", "").strip()
    if requested:
        selected = find_device(data, requested, set(runtimes))
        if selected is None:
            raise RuntimeError(
                f"POC_IOS_SIMULATOR_UDID {requested!r} is not an available iOS simulator."
            )
        if device_family_for_existing(selected[1], device_types) != "iPhone":
            raise RuntimeError(
                f"POC_IOS_SIMULATOR_UDID {requested!r} is not an iPhone-compatible simulator."
            )
        return requested, False

    sdk_version = active_ios_simulator_sdk_version()
    if sdk_version is not None:
        width = min(2, len(sdk_version))
        sdk_compatible = {
            runtime_id: runtime
            for runtime_id, runtime in runtimes.items()
            if runtime_version(runtime)[:width] <= sdk_version[:width]
        }
        if sdk_compatible:
            runtimes = sdk_compatible

    existing = choose_existing(data, runtimes, device_types)
    if existing is not None:
        return str(existing[1]["udid"]), False
    return create_device(runtimes, device_types), True


def state_for(udid: str) -> str:
    data = simctl_list()
    selected = find_device(data, udid, set(data.get("devices", {})))
    if selected is None:
        raise RuntimeError(f"Simulator {udid!r} was not found in simctl JSON output.")
    return str(selected[1].get("state", "Unknown"))


def main() -> int:
    if len(sys.argv) == 3 and sys.argv[1] == "--state":
        print(state_for(sys.argv[2]))
        return 0
    if len(sys.argv) != 1:
        print(f"Usage: {sys.argv[0]} [--state UDID]", file=sys.stderr)
        return 2
    udid, created = select()
    print(f"{udid}\t{'true' if created else 'false'}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError) as error:
        print(f"iOS simulator discovery failed: {error}", file=sys.stderr)
        raise SystemExit(1)
