from pathlib import Path

from setuptools import Distribution, setup
from setuptools.command.bdist_wheel import bdist_wheel


class BinaryDistribution(Distribution):
    def has_ext_modules(self):
        # Install the bundled native asset in the wheel's platform library.
        return True


class ProviderWheel(bdist_wheel):
    def get_tag(self):
        _, _, platform = super().get_tag()
        return "py3", "none", platform

    def run(self):
        asset_dir = Path(__file__).resolve().parent / "openfood_usda" / "_native"
        assets = (
            "libopenfood_usda_native.so",
            "libopenfood_usda_native.dylib",
            "openfood_usda_native.dll",
        )
        if sum((asset_dir / asset).is_file() for asset in assets) != 1:
            raise RuntimeError(
                "Stage exactly one prebuilt usda provider library before building its wheel."
            )
        super().run()


setup(distclass=BinaryDistribution, cmdclass={"bdist_wheel": ProviderWheel})
