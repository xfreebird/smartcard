using MoldSign.Desktop.Identity;

namespace MoldSign.Core.Tests;

/// <summary>Port of the Mac's unlock rules. The reader stands in for protected storage; nothing prompts.</summary>
public class IdentityUnlockSessionTests
{
    private static readonly byte[] s_first = [1, 2, 3], s_second = [1, 2, 4];

    private sealed class Time : TimeProvider
    {
        private long _seconds;
        public TimerCallback? Timer { get; private set; }
        public TimeSpan Due { get; private set; }

        public override long TimestampFrequency => 1;
        public override long GetTimestamp() => _seconds;
        public void Advance(int seconds) => _seconds += seconds;

        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            (Timer, Due) = (callback, dueTime);
            return new Stopped();
        }

        private sealed class Stopped : ITimer
        {
            public bool Change(TimeSpan dueTime, TimeSpan period) => true;
            public void Dispose() { }
            public ValueTask DisposeAsync() => ValueTask.CompletedTask;
        }
    }

    private sealed class Inline : SynchronizationContext
    {
        public override void Post(SendOrPostCallback d, object? state) => d(state);
    }

    private readonly Time _time = new();

    private IdentityUnlockSession Create(int minutes = 15) => new(minutes, _time, new Inline());

    /// <summary>Loads once and reports whether an earlier confirmation was used.</summary>
    private static async Task<bool> Read(IdentityUnlockSession session, byte[] der, string account = "first", bool silent = false)
    {
        bool? reused = null;
        var value = await session.LoadAsync(der, account, (confirmed, _) =>
        {
            Assert.Null(reused);
            reused = confirmed;
            return Task.FromResult<byte[]?>([9]);
        }, silent);
        Assert.Equal([9], value);
        return reused!.Value;
    }

    private static Task Cancelled(Func<Task> action) => Assert.ThrowsAnyAsync<OperationCanceledException>(action);

    [Fact]
    public async Task ReuseNeverExtendsTheFirstDeadline()
    {
        foreach (var minutes in (int[])[1, 5, 15, 30, 60])
        {
            var session = Create(minutes);
            List<byte[]> expired = [];
            session.Expired += expired.Add;
            Assert.False(await Read(session, s_first));
            Assert.Equal(TimeSpan.FromMinutes(minutes), _time.Due);
            _time.Advance(minutes * 60 - 1);
            session.ExpireDue();
            Assert.True(await Read(session, s_first));
            Assert.Empty(expired);
            _time.Advance(1);
            Assert.False(session.Contains(s_first));   // enforced even before the timer runs
            Assert.False(session.IsUnlocked);
            _time.Timer!(null);
            session.ExpireDue();
            Assert.Equal([s_first], expired);
            Assert.False(await Read(session, s_first));
        }
        foreach (var invalid in (int[])[-2, 61, int.MaxValue]) Assert.Equal(15, Create(invalid).Minutes);
    }

    [Fact]
    public async Task UntilLockedSurvivesTimeAndLockEndsEveryCard()
    {
        var session = Create(-1);
        await Read(session, s_first);
        await Read(session, s_second, "second");
        _time.Advance(86_400);
        session.ExpireDue();
        Assert.True(await Read(session, s_first));
        Assert.True(session.Contains(s_second));
        session.Lock();
        Assert.False(session.IsUnlocked);
        Assert.False(session.Contains(s_first));
        Assert.False(await Read(session, s_first));
    }

    [Fact]
    public async Task EveryTimeKeepsNothingAndAChangedDurationStartsOver()
    {
        var session = Create(0);
        Assert.False(await Read(session, s_first));
        Assert.False(session.Contains(s_first));
        Assert.False(await Read(session, s_first));
        session.Configure(15);
        await Read(session, s_first);
        session.Configure(15);
        Assert.True(await Read(session, s_first));
        session.Configure(-1);
        Assert.False(session.IsUnlocked);
    }

    [Fact]
    public async Task OneConfirmationCoversSavedDetailsAndKeepsTheOriginalDeadline()
    {
        var session = Create();
        await Read(session, s_first);
        Assert.True(await Read(session, s_second)); // each read still names its own certificate and account
        session.Forget("first");
        Assert.False(session.Contains(s_first));
        Assert.False(session.Contains(s_second));

        // A saved copy shares confirmation, but silent reads still need their own established scope.
        session = Create(1);
        List<string> expired = [];
        session.LocalCopyExpired += expired.Add;
        async Task<bool> Local()
        {
            var reused = false;
            Assert.NotNull(await session.LoadLocalCopyAsync("first", (confirmed, _) => { reused = confirmed; return Task.FromResult<byte[]?>([1]); }));
            return reused;
        }
        Assert.False(await Local());
        await Cancelled(() => Read(session, s_first, silent: true));
        _time.Advance(30);
        Assert.True(await Read(session, s_first));
        Assert.True(await Local());
        _time.Advance(30);
        session.ExpireDue();
        Assert.Equal(["first"], expired);
        Assert.False(session.IsUnlocked);
        Assert.False(await Read(session, s_first));
        session.Forget("first");
        Assert.False(session.IsUnlocked);
    }

    [Theory]
    [InlineData("expired")]
    [InlineData("locked")]
    [InlineData("forgotten")]
    public async Task AnUnlockedSavedCopyStaysOnItsFaceExactlyAsLongAsItsConfirmation(string end)
    {
        var session = Create(1);
        var copies = new OpenSavedCopies<string>(session);
        var hidden = 0;
        copies.Expired += () => hidden++;
        var document = DemoIdentity.Document(DemoIdentity.Certificate(),
            File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "windows", "src", "MoldSign.App", "Assets", "Demo", "portrait-1.jpg")))!;
        Assert.False(copies.Keep("first", s_first, document, "photo")); // nothing was confirmed
        await session.LoadLocalCopyAsync("first", (_, _) => Task.FromResult<byte[]?>([1]));
        Assert.True(copies.Keep("first", s_first, document, "photo"));
        Assert.Equal("photo", copies.Find(s_first)!.Portrait);
        Assert.Null(copies.Find(s_second)); // only the exact certificate
        Assert.False(session.Contains(s_first)); // never a grant for a live card
        switch (end)
        {
            case "expired": _time.Advance(60); session.ExpireDue(); break;
            case "locked": session.Lock(); break;
            default: session.Forget("first"); break;
        }
        Assert.Null(copies.Find(s_first));
        Assert.Equal(end == "expired" ? 1 : 0, hidden);

        session.Configure(0); // "every time": shown in its window only
        await session.LoadLocalCopyAsync("first", (_, _) => Task.FromResult<byte[]?>([1]));
        Assert.False(copies.Keep("first", s_first, document, "photo"));
    }

    [Fact]
    public async Task ADeclinedOrFailedReadCreatesNoGrantAndEndsAnExistingOne()
    {
        var session = Create();
        List<byte[]> expired = [];
        session.Expired += expired.Add;
        Assert.Null(await session.LoadAsync(s_first, "first", (_, _) => Task.FromResult<byte[]?>(null)));
        await Assert.ThrowsAsync<IOException>(() => session.LoadAsync(s_first, "first", (_, _) => throw new IOException()));
        Assert.False(session.IsUnlocked);
        Assert.Empty(expired);
        await Read(session, s_first);
        var attempts = 0;
        await Assert.ThrowsAsync<IOException>(() => session.LoadAsync(s_first, "first", (confirmed, _) =>
        {
            attempts++;
            Assert.True(confirmed);
            throw new IOException();
        }));
        Assert.Equal(1, attempts);
        Assert.Equal([s_first], expired);
        Assert.False(await Read(session, s_first));
    }

    [Fact]
    public async Task AFailedSilentReadRevokesAccessBeforeExpiryHandlersRun()
    {
        var session = Create();
        await Read(session, s_first);
        Task<bool>? refresh = null;
        session.Expired += certificate =>
        {
            Assert.False(session.Contains(certificate));
            refresh = Read(session, certificate, silent: true);
        };
        Assert.Null(await session.LoadAsync(s_first, "first", (_, _) => Task.FromResult<byte[]?>(null), silent: true));
        Assert.NotNull(refresh);
        await Cancelled(() => refresh);
        Assert.False(await Read(session, s_first));
    }

    [Fact]
    public async Task ALateReplyAfterLockForgetExpiryOrCancellationIsDiscardedAndCleared()
    {
        foreach (var end in (Action<IdentityUnlockSession, CancellationTokenSource>[])[
                     (session, _) => session.Lock(), (session, _) => session.Forget("first"), (_, source) => source.Cancel()])
        {
            var session = Create();
            using var source = new CancellationTokenSource();
            byte[] late = [7, 7];
            await Cancelled(() => session.LoadAsync(s_first, "first", (_, revoked) =>
            {
                end(session, source);
                Assert.True(revoked.IsCancellationRequested);
                return Task.FromResult<byte[]?>(late);
            }, cancellation: source.Token));
            Assert.Equal([0, 0], late);
            Assert.False(session.IsUnlocked);
            Assert.False(await Read(session, s_first));
        }

        var timed = Create(1);
        List<byte[]> expired = [];
        timed.Expired += expired.Add;
        await Read(timed, s_first);
        await Cancelled(() => timed.LoadAsync(s_first, "first", (_, _) => { _time.Advance(60); return Task.FromResult<byte[]?>([1]); }, silent: true));
        Assert.Equal([s_first], expired);
    }

    [Fact]
    public async Task ASilentLoadNeverPromptsAndOnlyOneLoadRuns()
    {
        var session = Create(1);
        IdentityUnlockSession.Reader never = (_, _) => throw new InvalidOperationException("read");
        await Cancelled(() => session.LoadAsync(s_first, "first", never, silent: true));
        await Read(session, s_first);
        await Cancelled(() => session.LoadAsync(s_first, "second", never, silent: true));
        Assert.True(await Read(session, s_first, silent: true));
        await session.LoadAsync(s_first, "first", async (_, _) =>
        {
            await Cancelled(() => session.LoadAsync(s_second, "second", never));
            return [1];
        });
        _time.Advance(60);
        await Cancelled(() => session.LoadAsync(s_first, "first", never, silent: true));
        await Cancelled(() => session.LoadAsync([], "first", never));
        Assert.False(session.IsUnlocked);
    }

    [Fact]
    public async Task RemovingTheSharedConfirmationRejectsAnotherCardsLateRead()
    {
        var session = Create();
        await Read(session, s_first);
        byte[] late = [7, 7];
        await Cancelled(() => session.LoadAsync(s_second, "second", (confirmed, _) =>
        {
            Assert.True(confirmed);
            session.Forget("first");
            return Task.FromResult<byte[]?>(late);
        }));
        Assert.Equal([0, 0], late);
        Assert.False(session.IsUnlocked);
        Assert.False(session.Contains(s_second));
    }
}
