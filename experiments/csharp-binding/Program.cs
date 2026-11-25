internal static class Program
{
    private static void Check(bool condition)
    {
        if (!condition)
            throw new InvalidOperationException("C# callback acceptance assertion failed.");
    }

    private static async Task Expect<T>(Task task) where T : Exception
    {
        try
        {
            await task;
        }
        catch (T)
        {
            return;
        }
        throw new InvalidOperationException($"Expected {typeof(T).Name}.");
    }

    private static async Task Main()
    {
        using var first = new Client();
        using var second = new Client();
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var release = new ManualResetEventSlim();
        Check(first.Register(1, query =>
        {
            entered.SetResult();
            if (!release.Wait(TimeSpan.FromSeconds(5)))
                throw new TimeoutException();
            return query + 1;
        }));
        Check(second.Register(1, query => query + 2));
        Check(!first.Register(1, query => query + 3));

        var pending = first.Search(1, 0);
        await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Check(first.Remove(1));
        await Expect<KeyNotFoundException>(first.Search(1, 0));
        Check(first.Register(1, query => query + 10));
        release.Set();
        Check(await pending == 1);
        Check(await second.Search(1, 0) == 2);
        var results = await Task.WhenAll(Enumerable.Range(0, 20).Select(i => first.Search(1, i)));
        Check(results.SequenceEqual(Enumerable.Range(10, 20)));
        Check(first.Register(2, _ => throw new InvalidOperationException("provider failure")));
        await Expect<ProviderException>(first.Search(2, 0));
        var asyncEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var asyncRelease = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        Check(first.RegisterAsync(3, async (query, token) =>
        {
            asyncEntered.SetResult();
            await asyncRelease.Task.WaitAsync(token);
            return query + 1;
        }));
        var asyncPending = first.SearchAsync(3, 40, TimeSpan.FromSeconds(5));
        await asyncEntered.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Check(!asyncPending.IsCompleted);
        Check(first.Remove(3));
        await Expect<KeyNotFoundException>(first.SearchAsync(3, 40, TimeSpan.FromSeconds(5)));
        Check(first.RegisterAsync(3, (query, _) => Task.FromResult(query + 2)));
        Check(await first.SearchAsync(3, 40, TimeSpan.FromSeconds(5)) == 42);
        asyncRelease.SetResult();
        Check(await asyncPending == 41);

        static async Task<int> WaitForCancellation(int _, CancellationToken token)
        {
            await Task.Delay(Timeout.InfiniteTimeSpan, token);
            return 0;
        }

        using var cancel = new CancellationTokenSource();
        Check(first.RegisterAsync(4, WaitForCancellation));
        var cancelled = first.SearchAsync(4, 0, TimeSpan.FromSeconds(5), cancel.Token);
        cancel.Cancel();
        await Expect<OperationCanceledException>(cancelled.WaitAsync(TimeSpan.FromSeconds(5)));
        await Expect<TimeoutException>(first.SearchAsync(
            4, 0, TimeSpan.FromMilliseconds(50)).WaitAsync(TimeSpan.FromSeconds(5)));
        Check(first.RegisterAsync(5,
            (_, _) => Task.FromException<int>(new InvalidOperationException("async provider failure"))));
        await Expect<ProviderException>(first.SearchAsync(5, 0, TimeSpan.FromSeconds(5)));
        using var disposingClient = new Client();
        var finishAfterDisposal = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        Check(disposingClient.RegisterAsync(1, (_, token) => finishAfterDisposal.Task.WaitAsync(token)));
        var detached = disposingClient.SearchAsync(1, 0, TimeSpan.FromSeconds(5));
        disposingClient.Dispose();
        finishAfterDisposal.SetResult(42);
        Check(await detached == 42);
        Check(OpenFood.Poc.Off.OffProvider.Register(first));
        Check(OpenFood.Poc.Usda.UsdaProvider.Register(first));
        Check(await first.SearchAsync(10, 1, TimeSpan.FromSeconds(5)) == 11);
        Check(await first.SearchAsync(20, 1, TimeSpan.FromSeconds(5)) == 21);
        await Expect<KeyNotFoundException>(second.SearchAsync(10, 1, TimeSpan.FromSeconds(5)));
        Console.WriteLine("PASS independent NuGet provider packages share one native client");
        using var stressed = new Client();
        const int operationCount = 64;
        int started = 0;
        var ready = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var finish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        Check(stressed.RegisterAsync(1, async (query, token) =>
        {
            if (Interlocked.Increment(ref started) == operationCount)
                ready.TrySetResult();
            await finish.Task.WaitAsync(token);
            return query;
        }));
        var operations = Enumerable.Range(0, operationCount)
            .Select(query => Task.Run(() => stressed.SearchAsync(1, query, TimeSpan.FromSeconds(10))))
            .ToArray();
        await ready.Task.WaitAsync(TimeSpan.FromSeconds(10));
        Check(stressed.Remove(1));
        stressed.Dispose();
        finish.SetResult();
        Check((await Task.WhenAll(operations)).SequenceEqual(Enumerable.Range(0, operationCount)));
        Console.WriteLine("PASS C# 64 concurrent async operations retained across removal and disposal");
        Console.WriteLine("PASS C# asynchronous P/Invoke registry, replacement, cancellation, and timeout");
        Console.WriteLine("PASS C# LibraryImport: SafeHandle, callback lifetime, isolation, replacement and typed errors");
    }
}
