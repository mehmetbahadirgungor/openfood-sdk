import errno
import os
import pathlib
import re
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from unittest.mock import patch

from coverage_reports import enforce, jvm_lines, jvm_main_archive, python
from measure_js_coverage import browser_profile, line_coverage, required_line_coverage, utf16_length, verify_files
from measure_rust_prod_coverage import attributed_lines, covered_lines, read_lcov


class CoverageTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = pathlib.Path(temporary.name)

    def write(self, path, source):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(source, encoding="utf-8")
        return file

    def test_javascript_uses_utf16_offsets_and_unions_hits_between_runs(self):
        script = "const symbol = 'µ🍎';\nexecute();\n"
        inner_start = utf16_length(script.splitlines(keepends=True)[0])
        end = utf16_length(script)
        hit = [(0, end, 1), (inner_start, end, 1)]
        miss = [(0, end, 1), (inner_start, end, 0)]
        self.assertEqual(line_coverage(script, [miss]), (1, 2))
        self.assertEqual(line_coverage(script, [hit, miss]), (2, 2))
        self.assertEqual(line_coverage(script, [miss, hit]), (2, 2))

    def test_javascript_rejects_unloaded_or_missing_production_files(self):
        self.write("source/openfood/src/client.ts", "execute();")
        node_modules = self.root / "node_modules"
        with self.assertRaisesRegex(ValueError, "openfood/dist/client.js"):
            verify_files(node_modules, self.root / "source")
        bundle = self.write("node_modules/openfood/dist/client.js", "execute();")
        self.write("node_modules/openfood/wasm/generated.js", "bootstrap();")
        self.assertEqual(verify_files(node_modules, self.root / "source"), {"openfood/dist/client.js"})
        with self.assertRaisesRegex(ValueError, "No executable JavaScript coverage"):
            required_line_coverage(bundle, [])

    def test_browser_profile_retries_after_a_late_helper_write(self):
        remove = shutil.rmtree

        def late_write(path):
            if not (path / "late-write").exists():
                (path / "late-write").touch()
                raise OSError(errno.ENOTEMPTY, "Directory not empty", path)
            remove(path)

        with patch("measure_js_coverage.shutil.rmtree", side_effect=late_write) as removal, browser_profile() as profile:
            self.assertTrue(profile.is_dir())
        self.assertEqual(removal.call_count, 2)
        self.assertFalse(profile.exists())

    def test_rust_unions_duplicate_lcov_records_and_excludes_inline_tests(self):
        source = self.write("fixture.rs", "fn f() {}\n#[cfg(test)]\nmod tests {\nfn fake() {}\n}\n")
        trace = self.write("fixture.lcov", "SF:fixture.rs\nDA:1,1\nDA:4,1\nend_of_record\n"
                           "SF:fixture.rs\nDA:1,0\nend_of_record\n")
        self.assertEqual(covered_lines(read_lcov(trace, self.root), {source}), (1, 1))

    def test_rust_rejects_missing_or_test_only_source_mappings(self):
        file = self.write("empty.rs", "#[cfg(test)]\nmod tests { fn fake() {} }\n")
        for report in ({}, {file: {2: 1}}):
            with self.assertRaisesRegex(ValueError, "No executable Rust coverage"):
                covered_lines(report, {file})

    def test_rust_inventory_can_measure_browser_only_executable_items(self):
        source = self.write("wasm.rs", """fn route() {
#[cfg(target_arch = "wasm32")]
{
    handle();
    flush();
}
#[cfg(target_arch = "wasm32")]
run();
native();
}
""")
        attribute = re.compile(r'#\[cfg\(target_arch = "wasm32"\)\]')
        self.assertEqual(attributed_lines(source, attribute), {2, 3, 4, 5, 6, 7, 8})

    def test_jacoco_counts_source_lines_once_even_across_classes(self):
        report = ET.fromstring("""<report><package name="org/openfood">
          <class name="org/openfood/A" sourcefilename="A.kt"/>
          <class name="org/openfood/A$Nested" sourcefilename="A.kt"/>
          <sourcefile name="A.kt"><line nr="1" ci="1"/><line nr="1" ci="0"/>
          <line nr="2" ci="0"/></sourcefile></package></report>""")
        self.assertEqual(jvm_lines(report), {"org/openfood/A.kt": {1: 1, 2: 0}})

    def test_jvm_archive_selection_ignores_attached_classifiers(self):
        self.write("openfood-jvm-0.1.0-sources.jar", "")
        self.write("openfood-jvm-0.1.0-javadoc.jar", "")
        with self.assertRaisesRegex(ValueError, "found 0"):
            jvm_main_archive(self.root, "openfood")
        distribution = self.write("openfood-jvm-0.1.0.jar", "")
        self.assertEqual(jvm_main_archive(self.root, "openfood"), distribution)
        self.write("openfood-jvm-0.1.1.jar", "")
        with self.assertRaisesRegex(ValueError, "found 2"):
            jvm_main_archive(self.root, "openfood")

    def test_python_inventory_is_derived_from_sources_even_if_wheel_omits_module(self):
        self.write("packages/python/openfood/openfood/_models.py", "def model(): pass\n")
        report = self.write("report.json", "{\"files\": {}}")
        with patch("coverage_reports.ROOT", self.root):
            with self.assertRaisesRegex(ValueError, "Installed Python wheel.*_models.py"):
                python(report, self.root / "site")

    def test_configured_host_executable_is_resolved_before_path(self):
        script = pathlib.Path(__file__).with_name("measure_host_coverage.sh")
        process = subprocess.run(
            ["env", f"DART={self.root / 'absent-dart'}", "bash", str(script), "dart"],
            check=False, capture_output=True, text=True,
        )
        self.assertNotEqual(process.returncode, 0)
        self.assertIn("Configured DART is not executable", process.stderr)

    def test_native_dart_consumer_uses_override_with_a_different_filename(self):
        cargo = self.write("bin/cargo", "#!/usr/bin/env bash\nexit 0\n")
        wrong = self.write("bin/dart", "#!/usr/bin/env bash\nexit 42\n")
        wrapper = self.write("dart-wrapper", '#!/usr/bin/env bash\nprintf "%s\\n" "$*" >> "$CALL_LOG"\n')
        for executable in (cargo, wrong, wrapper):
            executable.chmod(0o755)
        call_log = self.root / "calls"
        env = {**os.environ, "CARGO_TARGET_DIR": str(self.root),
               "CALL_LOG": str(call_log), "PATH": f"{cargo.parent}{os.pathsep}{os.environ['PATH']}"}
        script = pathlib.Path(__file__).resolve().parent.parent / "dart-native.sh"
        for override in (str(wrapper), os.path.relpath(wrapper, script.parents[2])):
            with self.subTest(override=override):
                call_log.write_text("", encoding="utf-8")
                process = subprocess.run(["bash", str(script)], env={**env, "DART": override},
                                         check=False, capture_output=True, text=True)
                self.assertEqual(process.returncode, 0, process.stderr)
                self.assertEqual(call_log.read_text(encoding="utf-8").splitlines(), ["pub get --offline", "analyze", "test"])

    def test_fails_below_approved_floor(self):
        with self.assertRaisesRegex(ValueError, "below 80%"):
            enforce("fixture", 79, 100)


if __name__ == "__main__":
    unittest.main()
