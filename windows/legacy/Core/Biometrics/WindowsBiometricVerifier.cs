using System.Runtime.InteropServices;

namespace MoldSign.Core;

public enum BiometricAvailability { Unavailable, Available, NotEnrolled, NoDevice, PolicyDisabled, RemoteSession }

public interface IBiometricVerifier
{
    Task<BiometricAvailability> AvailabilityAsync(CancellationToken cancellationToken = default);
    Task<bool> VerifyAsync(CancellationToken cancellationToken = default);
}

/// <summary>
/// System-pool fingerprint verification for the current interactive Windows account.
/// Availability checks never request a scan. Call VerifyAsync only for an explicit
/// foreground action and cancel it if the approval window loses focus.
/// </summary>
public sealed class WindowsBiometricVerifier : IBiometricVerifier
{
    // WINBIO_UNIT_SCHEMA has five ULONGs, five WCHAR[256] strings and two DWORDs.
    // Read only the first three ULONGs. Never marshal device names or serial numbers.
    internal const int UnitStride = 5 * 4 + 5 * 256 * 2 + 2 * 4;
    private const int UnknownId = unchecked((int)0x80098003);
    private readonly IWinBioApi _api;
    private readonly TimeSpan _timeout;
    private static int _verifying;
    private static long _serial;
    private static Pending? _pending;
    private static readonly WinBioVerified Callback = Complete;
    internal static bool IsVerifying => Volatile.Read(ref _verifying) != 0;

    public WindowsBiometricVerifier() : this(new WinBioApi(), TimeSpan.FromSeconds(30)) { }

    internal WindowsBiometricVerifier(IWinBioApi api, TimeSpan timeout) =>
        (_api, _timeout) = (api, timeout);

    public async Task<BiometricAvailability> AvailabilityAsync(CancellationToken cancellationToken = default) =>
        (await RunAsync(false, cancellationToken).ConfigureAwait(false)).Status;

    public async Task<bool> VerifyAsync(CancellationToken cancellationToken = default)
    {
        var result = await RunAsync(true, cancellationToken).ConfigureAwait(false);
        return result.Verified && !cancellationToken.IsCancellationRequested;
    }

    private readonly record struct Result(BiometricAvailability Status, bool Verified = false);

    private Task<Result> RunAsync(bool verify, CancellationToken cancellationToken)
    {
        // No queue of biometric requests. Cancellation resolves the UI even if a driver stalls.
        // Only the worker releases the single verification slot, after draining the callback.
        if (cancellationToken.IsCancellationRequested ||
            (verify && Interlocked.CompareExchange(ref _verifying, 1, 0) != 0))
            return Task.FromResult(default(Result));
        var completion = new TaskCompletionSource<Result>(TaskCreationOptions.RunContinuationsAsynchronously);
        var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, CancellationToken.None);
        deadline.CancelAfter(_timeout);
        var registration = deadline.Token.Register(() => completion.TrySetResult(default));
        // A sensor wait may last the full deadline. Keep pool threads free for timers and cancellation.
        _ = Task.Factory.StartNew(() =>
        {
            Result result;
            try
            {
                result = Inspect(verify, deadline.Token);
                deadline.Token.ThrowIfCancellationRequested();
            }
            catch (Exception) { result = default; } // No local account, sensor or driver details in errors.
            finally
            {
                registration.Dispose();
                deadline.Dispose();
                if (verify) Volatile.Write(ref _verifying, 0);
            }
            completion.TrySetResult(result);
        }, CancellationToken.None, verify ? TaskCreationOptions.LongRunning : TaskCreationOptions.None,
            TaskScheduler.Default);
        return completion.Task;
    }

    private Result Inspect(bool verify, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var status = _api.EnvironmentStatus();
        if (status != BiometricAvailability.Available) return new(status);
        var units = new HashSet<uint>();
        status = ListUnits(units);
        if (status != BiometricAvailability.Available) return new(status);
        token.ThrowIfCancellationRequested();
        var sid = _api.CurrentSid();
        try
        {
            var user = WinBioIdentity.FromSid(sid);
            var hr = _api.Open(out var handle);
            using var session = new Session(_api, handle);
            if (hr != 0 || session.IsInvalid) return new(Failure(hr));
            var enrolled = new HashSet<uint>();
            foreach (var unit in units)
            {
                token.ThrowIfCancellationRequested();
                status = Enrollment(handle, unit, in user);
                if (status == BiometricAvailability.Available) enrolled.Add(unit);
                else if (status != BiometricAvailability.NotEnrolled) return new(status);
            }
            if (enrolled.Count == 0) return new(BiometricAvailability.NotEnrolled);
            if (!verify) return new(BiometricAvailability.Available);
            if (!_api.IsForeground() || !SameAccount(sid)) return default;
            token.ThrowIfCancellationRequested();
            if (!VerifyOnce(handle, in user, enrolled, token) || token.IsCancellationRequested ||
                !_api.IsForeground() || !SameAccount(sid)) return default;
            return new(BiometricAvailability.Available, true);
        }
        finally { Array.Clear(sid, 0, sid.Length); }
    }

    private bool SameAccount(byte[] expected)
    {
        var current = _api.CurrentSid();
        try { return expected.AsSpan().SequenceEqual(current); }
        finally { Array.Clear(current, 0, current.Length); }
    }

    private BiometricAvailability ListUnits(HashSet<uint> units)
    {
        var hr = _api.Units(out var buffer, out var count);
        try
        {
            if (hr != 0) return Failure(hr);
            if (count == 0) return BiometricAvailability.NoDevice;
            if (count > 64 || buffer == 0) return BiometricAvailability.Unavailable;
            for (int i = 0; i < (int)count; i++)
            {
                var offset = checked(i * UnitStride);
                if (Marshal.ReadInt32(buffer, offset + 4) != WinBioApi.SystemPool ||
                    Marshal.ReadInt32(buffer, offset + 8) != WinBioApi.Fingerprint) continue;
                var unit = unchecked((uint)Marshal.ReadInt32(buffer, offset));
                if (unit == 0 || !units.Add(unit)) return BiometricAvailability.Unavailable;
            }
            return units.Count == 0 ? BiometricAvailability.NoDevice : BiometricAvailability.Available;
        }
        finally { if (buffer != 0) _api.Free(buffer); }
    }

    private BiometricAvailability Enrollment(uint handle, uint unit, in WinBioIdentity user)
    {
        var hr = _api.Enrollments(handle, unit, in user, out var factors, out var count);
        try
        {
            if (hr == UnknownId) return BiometricAvailability.NotEnrolled;
            if (hr != 0) return Failure(hr);
            if (count == 0) return BiometricAvailability.NotEnrolled;
            // The individual enrolled fingers do not need to leave WBF.
            return factors != 0 && count <= byte.MaxValue
                ? BiometricAvailability.Available : BiometricAvailability.Unavailable;
        }
        finally { if (factors != 0) _api.Free(factors); }
    }

    private static BiometricAvailability Failure(int hr) => unchecked((uint)hr) switch
    {
        0x80098032 => BiometricAvailability.PolicyDisabled, // WINBIO_E_DISABLED
        0x80098038 => BiometricAvailability.RemoteSession,  // WINBIO_E_NOT_ACTIVE_CONSOLE
        _ => BiometricAvailability.Unavailable
    };

    private sealed class Session : SafeHandle
    {
        private readonly IWinBioApi _api;
        internal Session(IWinBioApi api, uint id) : base(IntPtr.Zero, true)
        {
            _api = api;
            SetHandle(unchecked((nint)id));
        }
        public override bool IsInvalid => handle == IntPtr.Zero;
        protected override bool ReleaseHandle()
        {
            try { return _api.Close(unchecked((uint)handle)) == 0; }
            catch (Exception) { return false; }
        }
    }

    private sealed class Pending(nint id)
    {
        internal readonly nint Id = id;
        internal readonly TaskCompletionSource<uint> Unit = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    // Keep the native delegate rooted for the lifetime of the process. A delayed callback
    // can only address its own operation, never a freed GCHandle or the next caller.
    private static void Complete(nint context, int status, uint unit, byte match, uint rejectDetail)
    {
        var pending = Volatile.Read(ref _pending);
        if (pending != null && pending.Id == context)
            pending.Unit.TrySetResult(status == 0 && match == 1 && rejectDetail == 0 ? unit : 0);
    }

    private bool VerifyOnce(uint handle, in WinBioIdentity user, HashSet<uint> enrolled, CancellationToken token)
    {
        // WinBioAsyncOpenSession requires Windows 8. Use the Windows 7 callback API with
        // WinBioOpenSession for the full target range and drain it before closing.
        // https://learn.microsoft.com/windows/win32/api/winbio/nf-winbio-winbioverifywithcallback
        // https://learn.microsoft.com/windows/win32/api/winbio/nf-winbio-winbiowait
        var id = Interlocked.Increment(ref _serial);
        if (id > int.MaxValue) return false;
        var pending = new Pending((nint)id);
        Volatile.Write(ref _pending, pending);
        try
        {
            if (token.IsCancellationRequested || _api.Verify(handle, in user, Callback, pending.Id) != 0) return false;
            try { pending.Unit.Task.Wait(token); }
            catch (OperationCanceledException) { _api.Cancel(handle); }
            // WinBioWait must never run on the UI thread or inside a WBF callback.
            return _api.Wait(handle) == 0 && !token.IsCancellationRequested &&
                enrolled.Contains(pending.Unit.Task.GetAwaiter().GetResult());
        }
        finally { Volatile.Write(ref _pending, null); }
    }
}
