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
        var asyncPending = Client.SearchAsync(async (query, token) =>
        {
            asyncEntered.SetResult();
            await asyncRelease.Task.WaitAsync(token);
            return query + 1;
        }, 40, TimeSpan.FromSeconds(5));
        await asyncEntered.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Check(!asyncPending.IsCompleted);
        asyncRelease.SetResult();
        Check(await asyncPending == 41);

        static async Task<int> WaitForCancellation(int _, CancellationToken token)
        {
            await Task.Delay(Timeout.InfiniteTimeSpan, token);
            return 0;
        }

        using var cancel = new CancellationTokenSource();
        var cancelled = Client.SearchAsync(WaitForCancellation, 0, TimeSpan.FromSeconds(5), cancel.Token);
        cancel.Cancel();
        await Expect<OperationCanceledException>(cancelled.WaitAsync(TimeSpan.FromSeconds(5)));
        await Expect<TimeoutException>(Client.SearchAsync(
            WaitForCancellation, 0, TimeSpan.FromMilliseconds(50)).WaitAsync(TimeSpan.FromSeconds(5)));
        await Expect<ProviderException>(Client.SearchAsync(
            (_, _) => Task.FromException<int>(new InvalidOperationException("async provider failure")),
            0, TimeSpan.FromSeconds(5)));
        Console.WriteLine("PASS C# asynchronous P/Invoke completion, cancellation, and timeout");
        Console.WriteLine("PASS C# LibraryImport: SafeHandle, callback lifetime, isolation, replacement and typed errors");
    }
}
