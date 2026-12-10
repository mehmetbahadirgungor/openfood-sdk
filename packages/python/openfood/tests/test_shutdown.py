"""Exercise installed-wheel shutdown in real CPython subprocesses."""

import argparse
import atexit
import asyncio
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import gc
import os
from pathlib import Path
import signal
import subprocess
import sys
from threading import Event
import unittest
import weakref


CASES = ("diagnostics", "pending", "cancel", "destroy", "completion")
if hasattr(os, "fork"):
    CASES += ("fork",)
SUCCESS = "OpenFood shutdown probe passed"


async def diagnostics():
    from openfood import ClientConfig, ErrorCode, FoodProvider, LogLevel, OpenFoodClient
    from openfood import ProviderCapabilities, SdkError

    class Pantry(FoodProvider):
        capabilities = ProviderCapabilities(id_lookup=True)

        def __init__(self, provider_id):
            self.id = provider_id

        async def get_by_id(self, external_id, options):
            raise SdkError(ErrorCode.AUTHENTICATION)

    async def lookup(provider_id, level):
        async with OpenFoodClient(config=ClientConfig(log_level=level),
                                  providers=[Pantry(provider_id)]) as client:
            result = await client.get_by_id("private-record-value", provider=provider_id)
            assert result.provider_results[0].outcome.error.code == ErrorCode.AUTHENTICATION

    await asyncio.gather(lookup("audible", LogLevel.DEBUG), lookup("quiet", LogLevel.NONE))


async def pending_or_cancel(*, cancel):
    from openfood import CancellationToken, ErrorCode, FoodProvider, OpenFoodClient
    from openfood import ProviderCapabilities, SdkError, _native

    entered, released = asyncio.Event(), asyncio.Event()

    class Pantry(FoodProvider):
        id = "pantry"
        capabilities = ProviderCapabilities(id_lookup=True)

        async def get_by_id(self, external_id, options):
            entered.set()
            try:
                await asyncio.Future()
            finally:
                released.set()

    client = OpenFoodClient(providers=[Pantry()])
    token = CancellationToken()
    task = asyncio.create_task(client.get_by_id("oats", provider="pantry", cancellation=token))
    await entered.wait()
    if not cancel:
        # This independent native wait has no completing event and no Task for
        # asyncio.run() to cancel. Interpreter shutdown must retire it.
        _native.CancellationToken().when_cancelled()
        return released

    token.cancel()
    try:
        await task
    except SdkError as error:
        assert error.code == ErrorCode.CANCELLED
    else:
        raise AssertionError("the request ignored explicit cancellation")
    await released.wait()
    await asyncio.gather(client.close(), client.close())
    return released


async def destroy_clients():
    from openfood import Food, FoodIdentity, FoodProvider, OpenFoodClient, Provenance
    from openfood import ProviderCapabilities

    class Pantry(FoodProvider):
        id = "pantry"
        capabilities = ProviderCapabilities(id_lookup=True)

        async def get_by_id(self, external_id, options):
            return Food(identity=FoodIdentity(provider_id=self.id, external_id=external_id),
                        name="Oats", provenance=Provenance(retrieved_at="2026-01-01T00:00:00Z"))

    for index in range(4):
        provider = Pantry()
        reference = weakref.ref(provider)
        client = OpenFoodClient(providers=[provider])
        result = await client.get_by_id("oats", provider="pantry")
        assert result.items[0].primary.name == "Oats"
        if index % 2 == 0:
            await client.close()
        del client, provider
        gc.collect()
        assert reference() is None, "a completed lookup retained its Python provider"


def completion_during_exit():
    wakeup, release, returned = Event(), Event(), Event()

    def verify_drained():
        assert returned.is_set(), "the completion worker outlived the shutdown barrier"

        async def verify_closed():
            try:
                await OpenFoodClient().close()
            except SdkError as error:
                assert error.code == ErrorCode.CLIENT_CLOSED
            else:
                raise AssertionError("native work was accepted after the shutdown barrier")

        asyncio.run(verify_closed())
        print(SUCCESS)

    # Exit callbacks are LIFO. Release the worker before the SDK barrier, and
    # verify that it returned and that new work is rejected after the barrier.
    atexit.register(verify_drained)
    from openfood import ErrorCode, OpenFoodClient, SdkError, _native

    atexit.register(release.set)

    class WakeupLoop(asyncio.SelectorEventLoop):
        def _write_to_self(self):
            super()._write_to_self()
            wakeup.set()
            if not release.wait(5):
                raise AssertionError("exit callback did not release the completion")
            returned.set()

    async def complete():
        token = _native.CancellationToken()
        token.cancel()
        await token.when_cancelled()

    loop = WakeupLoop()
    try:
        loop.run_until_complete(complete())
        assert wakeup.wait(5), "the completion did not enter the asyncio wakeup"
    finally:
        loop.close()


def fork_and_exit():
    from openfood import ErrorCode, OpenFoodClient, SdkError

    async def close_client(*, inherited):
        try:
            await OpenFoodClient().close()
        except SdkError as error:
            assert inherited and error.code == ErrorCode.CLIENT_CLOSED
        else:
            assert not inherited, "the child admitted work on its parent's runtime"

    # Fork before the first use remains supported. After the parent has a
    # runtime, the child must reject inherited work and still exit normally.
    for case in ("before", "unrelated", "inherited"):
        if case == "unrelated":
            asyncio.run(close_client(inherited=False))
        pid = os.fork()
        if pid == 0:
            # A regressed teardown must fail instead of leaving an orphan.
            signal.alarm(10)
            if case != "unrelated":
                asyncio.run(close_client(inherited=case == "inherited"))
            sys.exit(0)
        _, status = os.waitpid(pid, 0)
        assert os.waitstatus_to_exitcode(status) == 0, f"forked child exited with status {status}"


def child(case):
    if case == "completion":
        completion_during_exit()
        return
    if case == "diagnostics":
        asyncio.run(diagnostics())
    elif case == "destroy":
        asyncio.run(destroy_clients())
    elif case == "fork":
        fork_and_exit()
    else:
        assert asyncio.run(pending_or_cancel(cancel=case == "cancel")).is_set()
    print(SUCCESS)


def probe(case):
    try:
        result = subprocess.run([sys.executable, str(Path(__file__).resolve()), "--child", case],
                                capture_output=True, text=True, timeout=15)
    except subprocess.TimeoutExpired:
        return "subprocess exceeded the shutdown timeout"
    problems = ("Exception ignored", "Task was destroyed", "was never awaited")
    if (result.returncode or SUCCESS not in result.stdout
            or any(problem in result.stderr for problem in problems)):
        return f"exit={result.returncode}\n{result.stdout}{result.stderr}"
    if case == "diagnostics":
        if ("food provider response could not be used" not in result.stderr
                or 'provider="audible"' not in result.stderr
                or 'code="authentication"' not in result.stderr
                or "quiet" in result.stderr or "private-record-value" in result.stderr):
            return f"unexpected diagnostics\n{result.stderr}"
    return None


class ShutdownTests(unittest.TestCase):
    def test_installed_wheel_shutdown(self):
        for case in CASES:
            with self.subTest(case=case):
                self.assertIsNone(probe(case))


def stress(iterations, jobs):
    cases = [CASES[index % len(CASES)] for index in range(iterations)]
    passed, failures = Counter(), 0
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        for index, (case, error) in enumerate(zip(cases, pool.map(probe, cases)), 1):
            if error is None:
                passed[case] += 1
            else:
                failures += 1
                if failures <= 10:
                    print(f"Attempt {index} ({case}) failed: {error}", file=sys.stderr)
    print(f"{sum(passed.values())}/{iterations} subprocesses passed; {failures} failed")
    for case in CASES:
        print(f"{case}: {passed[case]} passed")
    return int(bool(failures))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--child", choices=CASES)
    mode.add_argument("--stress", type=int, metavar="ITERATIONS")
    parser.add_argument("--jobs", type=int, default=1)
    args = parser.parse_args()
    if args.child is not None:
        child(args.child)
    else:
        if args.stress < 1 or args.jobs < 1:
            parser.error("iterations and jobs must be positive")
        sys.exit(stress(args.stress, args.jobs))
