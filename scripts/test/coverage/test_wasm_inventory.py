import pathlib
import tempfile
import unittest
from unittest.mock import patch

from measure_wasm_coverage import dart_browser_scope


class WasmInventoryTests(unittest.TestCase):
    def test_rust_browser_inventory_rejects_missing_individual_conditional_block(self):
        with tempfile.TemporaryDirectory() as directory:
            source = pathlib.Path(directory) / "bindings/dart/src/api.rs"
            source.parent.mkdir(parents=True)
            source.write_text(
                'fn register() {\n#[cfg(target_arch = "wasm32")]\nweb();\n'
                '#[cfg(target_arch = "wasm32")]\nunsupported();\n}\n',
                encoding="utf-8",
            )
            with patch("measure_wasm_coverage.ROOT", pathlib.Path(directory)):
                with self.assertRaisesRegex(ValueError, r"api\.rs:4"):
                    dart_browser_scope({source: {3: 1}})
