using System.Runtime.InteropServices;

namespace MoldSign.Core.Tests;

/// <summary>Only fabricated SIDs and unmanaged test buffers. No WinBio calls or sensor access.</summary>
public sealed class BiometricsTests
{
    private static byte[] Account() => Hex.Decode("01050000000000051500000001000000020000000300000004000000");
    // Only bounds a wait for something that must happen. A busy CI machine can take over five seconds to schedule it.
    private static readonly TimeSpan Limit = TimeSpan.FromMinutes(1);

    private sealed class Fake : IWinBioApi
    {
        internal BiometricAvailability Environment = BiometricAvailability.Available;
        internal bool Foreground = true, Defer, NullUnits, NullFactors, ThrowDuringProbe;
        internal byte[] Sid = Account();
        internal (int Id, int Pool, int Factor)[] Devices = [(7, 1, 8)];
        internal HashSet<uint> Enrolled = [7];
        internal nuint? UnitCount, FactorCount;
        internal int OpenStatus, EnrollmentStatus, StartStatus, WaitStatus, CallbackStatus;
        internal uint MatchedUnit = 7, Reject;
        internal byte Match = 1;
        internal readonly List<byte[]> Identities = [];
        internal readonly List<uint> Queries = [];
        internal readonly List<string> Events = [];
        internal readonly TaskCompletionSource<Action> Started = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal int Allocations, Frees, Opens, Closes, Attempts, Calls;
        internal uint ClosedSession;
        internal const uint Session = 0xf1234567; // exercise the high bit on both process architectures
        internal WindowsBiometricVerifier Verifier => new(this, Limit);

        public BiometricAvailability EnvironmentStatus()
        {
            Calls++;
            if (ThrowDuringProbe) throw new DllNotFoundException();
            return Environment;
        }

        public bool IsForeground() => Foreground;
        public byte[] CurrentSid() => (byte[])Sid.Clone();
        private nint Allocate(int size)
        {
            Allocations++;
            return Marshal.AllocHGlobal(size);
        }

        public int Units(out nint units, out nuint count)
        {
            count = UnitCount ?? (nuint)Devices.Length;
            units = 0;
            if (NullUnits || Devices.Length == 0) return 0;
            units = Allocate(2588 * Devices.Length);
            for (var i = 0; i < Devices.Length; i++)
            {
                Marshal.WriteInt32(units, 2588 * i, Devices[i].Id);
                Marshal.WriteInt32(units, 2588 * i + 4, Devices[i].Pool);
                Marshal.WriteInt32(units, 2588 * i + 8, Devices[i].Factor);
            }
            return 0;
        }

        public int Open(out uint session)
        {
            Opens++;
            session = OpenStatus == 0 ? Session : 0;
            return OpenStatus;
        }

        public int Enrollments(uint session, uint unit, in WinBioIdentity user, out nint factors, out nuint count)
        {
            Queries.Add(unit);
            Identities.Add(MemoryMarshal.AsBytes(new[] { user }.AsSpan()).ToArray());
            count = FactorCount ?? (Enrolled.Contains(unit) ? (nuint)1 : 0);
            factors = count != 0 && !NullFactors ? Allocate(1) : 0;
            return EnrollmentStatus;
        }

        public int Verify(uint session, in WinBioIdentity user, WinBioVerified callback, nint context)
        {
            Attempts++;
            Events.Add("verify");
            Identities.Add(MemoryMarshal.AsBytes(new[] { user }.AsSpan()).ToArray());
            void Complete() => callback(context, CallbackStatus, MatchedUnit, Match, Reject);
            Started.TrySetResult(Complete);
            if (!Defer && StartStatus == 0) Complete();
            return StartStatus;
        }

        public int Cancel(uint session) { Events.Add("cancel"); return 0; }
        public int Wait(uint session) { Events.Add("wait"); return WaitStatus; }
        public int Close(uint session)
        {
            Events.Add("close");
            ClosedSession = session;
            Closes++;
            return 0;
        }
        public void Free(nint address) { Frees++; Marshal.FreeHGlobal(address); }
    }

    [Fact]
    public async Task Availability_reads_only_system_fingerprints_and_verification_binds_the_exact_SID()
    {
        var api = new Fake { Devices = [(3, 2, 8), (5, 1, 2), (6, 1, 8), (7, 1, 8)] };
        var verifier = api.Verifier;
        Assert.Equal(BiometricAvailability.Available, await verifier.AvailabilityAsync());
        Assert.Equal([6u, 7u], api.Queries.Order());
        Assert.Equal(0, api.Attempts);
        Assert.Equal(api.Allocations, api.Frees);
        Assert.Equal(1, api.Closes);
        Assert.True(await verifier.VerifyAsync());
        Assert.Equal(1, api.Attempts);
        Assert.Equal(["close", "verify", "wait", "close"], api.Events);
        Assert.Equal(Fake.Session, api.ClosedSession);
        Assert.Equal(2, api.Opens);
        Assert.Equal(api.Allocations, api.Frees);
        Assert.Equal(2588, WindowsBiometricVerifier.UnitStride);
        Assert.Equal(76, Marshal.SizeOf<WinBioIdentity>());
        var expected = new byte[76];
        expected[0] = 3;
        expected[4] = (byte)api.Sid.Length;
        api.Sid.CopyTo(expected, 8);
        Assert.NotEmpty(api.Identities);
        Assert.All(api.Identities, encoded => Assert.Equal(expected, encoded));
    }

    [Theory]
    [InlineData("disabled", BiometricAvailability.PolicyDisabled)]
    [InlineData("remote", BiometricAvailability.RemoteSession)]
    [InlineData("no-device", BiometricAvailability.NoDevice)]
    [InlineData("private", BiometricAvailability.NoDevice)]
    [InlineData("unknown-user", BiometricAvailability.NotEnrolled)]
    [InlineData("zero-enrollments", BiometricAvailability.NotEnrolled)]
    [InlineData("missing-dll", BiometricAvailability.Unavailable)]
    [InlineData("not-console", BiometricAvailability.RemoteSession)]
    [InlineData("policy-changed", BiometricAvailability.PolicyDisabled)]
    [InlineData("unexpected-status", BiometricAvailability.Unavailable)]
    [InlineData("unit-overflow", BiometricAvailability.Unavailable)]
    [InlineData("unit-null", BiometricAvailability.Unavailable)]
    [InlineData("factor-overflow", BiometricAvailability.Unavailable)]
    [InlineData("factor-null", BiometricAvailability.Unavailable)]
    [InlineData("invalid-sid", BiometricAvailability.Unavailable)]
    [InlineData("long-sid", BiometricAvailability.Unavailable)]
    public async Task Unavailable_accounts_never_start_an_authentication(string scenario, BiometricAvailability expected)
    {
        var api = new Fake();
        switch (scenario)
        {
            case "disabled": api.Environment = BiometricAvailability.PolicyDisabled; break;
            case "remote": api.Environment = BiometricAvailability.RemoteSession; break;
            case "no-device": api.Devices = []; break;
            case "private": api.Devices = [(7, 2, 8)]; break;
            case "unknown-user": api.EnrollmentStatus = unchecked((int)0x80098003); break;
            case "zero-enrollments": api.Enrolled.Clear(); break;
            case "missing-dll": api.ThrowDuringProbe = true; break;
            case "not-console": api.OpenStatus = unchecked((int)0x80098038); break;
            case "policy-changed": api.EnrollmentStatus = unchecked((int)0x80098032); break;
            case "unexpected-status": api.EnrollmentStatus = 1; break;
            case "unit-overflow": api.UnitCount = nuint.MaxValue; break;
            case "unit-null": api.NullUnits = true; break;
            case "factor-overflow": api.FactorCount = nuint.MaxValue; break;
            case "factor-null": api.NullFactors = true; break;
            case "invalid-sid": api.Sid[1] = 0; break;
            case "long-sid": api.Sid = new byte[69]; break;
        }
        Assert.Equal(expected, await api.Verifier.AvailabilityAsync());
        Assert.False(await api.Verifier.VerifyAsync());
        Assert.Equal(0, api.Attempts);
        Assert.Equal(api.Allocations, api.Frees);
        Assert.Equal(api.OpenStatus == 0 ? api.Opens : 0, api.Closes);
    }

    [Theory]
    [InlineData("failed-start")]
    [InlineData("no-match")]
    [InlineData("reject-detail")]
    [InlineData("unknown-unit")]
    [InlineData("unenrolled-unit")]
    [InlineData("bad-capture")]
    [InlineData("wait-error")]
    [InlineData("callback-cancelled")]
    public async Task Exactly_one_attempt_even_on_capture_errors(string failure)
    {
        var api = new Fake { Devices = [(7, 1, 8), (8, 1, 8)] };
        switch (failure)
        {
            case "failed-start": api.StartStatus = -1; break;
            case "no-match": api.Match = 0; break;
            case "reject-detail": api.Reject = 1; break;
            case "unknown-unit": api.MatchedUnit = 42; break;
            case "unenrolled-unit": api.MatchedUnit = 8; break;
            case "bad-capture": api.CallbackStatus = unchecked((int)0x80098008); break;
            case "wait-error": api.WaitStatus = -1; break;
            case "callback-cancelled": api.CallbackStatus = unchecked((int)0x80098004); break;
        }
        Assert.False(await api.Verifier.VerifyAsync());
        Assert.Equal(1, api.Attempts);
        Assert.Equal(1, api.Closes);
        Assert.Equal(api.Allocations, api.Frees);
    }

    [Fact]
    public async Task No_background_scan_and_no_success_after_account_or_focus_changes()
    {
        var background = new Fake { Foreground = false };
        Assert.False(await background.Verifier.VerifyAsync());
        Assert.Equal(0, background.Attempts);
        foreach (var switchUser in new[] { false, true })
        {
            var api = new Fake { Defer = true };
            var pending = api.Verifier.VerifyAsync();
            var complete = await api.Started.Task.WaitAsync(Limit);
            if (switchUser) api.Sid[^1] ^= 1;
            else api.Foreground = false;
            complete();
            Assert.False(await pending);
            Assert.Equal(1, api.Attempts);
            Assert.Equal(1, api.Closes);
        }
    }

    [Fact]
    public async Task Cancel_during_scan_drains_once_and_late_callback_cannot_unlock_a_new_session()
    {
        using var cancellation = new CancellationTokenSource();
        var first = new Fake { Defer = true };
        var verify = first.Verifier.VerifyAsync(cancellation.Token);
        var late = await first.Started.Task.WaitAsync(Limit);
        var next = new Fake { Defer = true, Match = 0 };
        Assert.False(await next.Verifier.VerifyAsync());
        Assert.Equal(0, next.Calls);
        cancellation.Cancel();
        Assert.False(await verify.WaitAsync(Limit));
        await Drain();
        Assert.Equal(["verify", "cancel", "wait", "close"], first.Events);
        var later = next.Verifier.VerifyAsync();
        var reject = await next.Started.Task.WaitAsync(Limit);
        late();
        reject();
        Assert.False(await later);
        Assert.Equal(1, next.Attempts);
    }

    [Fact]
    public async Task Precancelled_and_timed_out_operations_are_denied()
    {
        var api = new Fake { Defer = true };
        Assert.False(await api.Verifier.VerifyAsync(new CancellationToken(true)));
        Assert.Equal(0, api.Calls);
        var verifier = new WindowsBiometricVerifier(api, TimeSpan.FromSeconds(1));
        Assert.False(await verifier.VerifyAsync().WaitAsync(Limit));
        await Drain();
        Assert.Equal(["verify", "cancel", "wait", "close"], api.Events);
    }

    private static async Task Drain()
    {
        using var limit = new CancellationTokenSource(Limit);
        while (WindowsBiometricVerifier.IsVerifying) await Task.Delay(5, limit.Token);
    }
}
