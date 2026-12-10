"""Run with installed OpenFood wheels and a host C compiler on Linux."""

import asyncio
import os
from pathlib import Path
import subprocess
import sys
import tempfile


async def request_and_close():
    from openfood import OpenFoodClient
    from openfood_usda import UsdaProvider

    provider = UsdaProvider.with_proxy(
        base_url="https://openfood-blocked-resolver.invalid/fdc/v1"
    )
    fd = int(os.environ["OPENFOOD_RESOLVER_READ"])
    loop = asyncio.get_running_loop()
    ready = loop.create_future()

    def read_ready():
        loop.remove_reader(fd)
        ready.set_result(os.read(fd, 1))

    async with OpenFoodClient(providers=[provider]) as client:
        request = asyncio.create_task(client.get_by_id("123", provider="usda"))
        loop.add_reader(fd, read_ready)
        assert await ready == b"R", "the native resolver did not start"
        request.cancel()
        try:
            await request
        except asyncio.CancelledError:
            pass
        else:
            raise AssertionError("the request did not cancel")


def check_exit(library):
    ready_read, ready_write = os.pipe()
    release_read, release_write = os.pipe()
    env = dict(os.environ, LD_PRELOAD=str(library), NO_PROXY="*", no_proxy="*",
               OPENFOOD_RESOLVER_READ=str(ready_read), OPENFOOD_RESOLVER_READY=str(ready_write),
               OPENFOOD_RESOLVER_RELEASE=str(release_read))
    try:
        with subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "--child"],
                              env=env, pass_fds=(ready_read, ready_write, release_read),
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as child:
            try:
                stdout, stderr = child.communicate(timeout=10)
            except subprocess.TimeoutExpired as error:
                # Release the injected wait only after the check has failed.
                os.write(release_write, b"R")
                try:
                    stdout, stderr = child.communicate(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()
                    stdout, stderr = child.communicate()
                raise AssertionError(f"child did not exit with DNS blocked\n{stdout}{stderr}") from error
            assert child.returncode == 0 and "request cancelled and client closed" in stdout, stderr
    finally:
        for fd in (ready_read, ready_write, release_read, release_write):
            os.close(fd)


if __name__ == "__main__":
    if sys.argv[1:] == ["--child"]:
        asyncio.run(request_and_close())
        print("request cancelled and client closed")
    else:
        with tempfile.TemporaryDirectory() as temporary:
            library = Path(temporary, "resolver.so")
            source = Path(__file__).with_name("blocked-resolver.c")
            subprocess.run([os.environ.get("CC", "cc"), "-fPIC", "-shared", "-O2", "-o", library,
                            source, "-ldl"], check=True)
            check_exit(library)
        print("Python exited with the native DNS lookup still blocked.")
