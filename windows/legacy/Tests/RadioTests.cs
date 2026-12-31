using System.Runtime.InteropServices;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;
using static MoldSign.Core.GattNative;

namespace MoldSign.Legacy.Tests;

public sealed class RadioTests
{
    // Only bounds a wait for something that must happen. A busy CI machine can take over five seconds to schedule it.
    private static readonly TimeSpan Timeout = TimeSpan.FromMinutes(1);

    private static Characteristic ToPhone => new()
    {
        Service = 1, Attribute = 2, Value = 3, Id = new Uuid { Long = PhoneGatt.ToPhone }, Write = 1
    };

    private static Characteristic ToComputer => new()
    {
        Service = 1, Attribute = 4, Value = 5, Id = new Uuid { Long = PhoneGatt.ToComputer }, Notify = 1
    };

    [Fact]
    public void GattProfileRequiresUniqueCharacteristicsWithResponseAndNotify()
    {
        Assert.Equal(new Guid("c19efc63-1ba4-46ff-bb2f-55999bba8864"), PhoneGatt.Service);
        Assert.Equal(new Guid("1cd9562e-5253-4a96-9ce7-3913eec4552f"), PhoneGatt.ToPhone);
        Assert.Equal(new Guid("008ca4f3-59a5-403d-9c3f-425c69157b08"), PhoneGatt.ToComputer);
        var actual = Select(1, [ToComputer, ToPhone]);
        Assert.Equal(ToPhone, actual.Write);
        Assert.Equal(ToComputer, actual.Notify);
        var unacknowledged = ToPhone;
        unacknowledged.Write = 0;
        unacknowledged.WriteWithoutResponse = 1;
        Assert.Throws<IOException>(() => Select(1, [unacknowledged, ToComputer]));
        Assert.Throws<IOException>(() => Select(1, [ToPhone, ToComputer, ToPhone]));
        Assert.Throws<IOException>(() => Select(1, [ToPhone]));
        Assert.Throws<IOException>(() => Select(2, [ToPhone, ToComputer]));
    }

    [Fact]
    public void Win32LayoutsAndNotificationsRespectHeaderAndAttBounds()
    {
        Assert.Equal(20, Marshal.SizeOf<Uuid>());
        Assert.Equal(24, Marshal.SizeOf<Service>());
        Assert.Equal(36, Marshal.SizeOf<Characteristic>());
        Assert.Equal(32, Marshal.SizeOf<Descriptor>());
        Assert.Equal(40, Marshal.SizeOf<Registration>());
        Assert.Equal(80, Marshal.SizeOf<Configuration>());
        Assert.Equal(IntPtr.Size * 3, Marshal.SizeOf<Changed>());
        var buffer = Marshal.AllocHGlobal(517);
        try
        {
            var change = new Changed { Attribute = 5, Value = buffer, ValueBytes = (UIntPtr)516 };
            var expected = Enumerable.Range(0, 512).Select(i => (byte)i).ToArray();
            Marshal.WriteInt32(buffer, expected.Length);
            Marshal.Copy(expected, 0, IntPtr.Add(buffer, 4), expected.Length);
            Assert.Equal(expected, Notification(change, ToComputer));
            change.Attribute = 3;
            Assert.Throws<IOException>(() => Notification(change, ToComputer));
            change.Attribute = 5;
            change.ValueBytes = (UIntPtr)515;
            Assert.Throws<IOException>(() => Notification(change, ToComputer));
            change.ValueBytes = (UIntPtr)517;
            Marshal.WriteInt32(buffer, 513);
            Assert.Throws<IOException>(() => Notification(change, ToComputer));
            Marshal.WriteInt32(buffer, -1);
            Assert.Throws<IOException>(() => Notification(change, ToComputer));
            change.Value = IntPtr.Zero;
            Assert.Throws<IOException>(() => Notification(change, ToComputer));
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    [Fact]
    public void ServiceDiscoveryRejectsExcessiveAndChangingNativeCounts()
    {
        const int more = unchecked((int)0x800700ea);
        Assert.Throws<IOException>(() => Table<Service>((ushort capacity, IntPtr data, out ushort count) =>
        {
            Assert.Equal(0, capacity);
            Assert.Equal(IntPtr.Zero, data);
            count = ushort.MaxValue;
            return more;
        }));
        Assert.Throws<IOException>(() => Table<Service>((ushort capacity, IntPtr _, out ushort count) =>
        {
            count = capacity == 0 ? (ushort)2 : (ushort)1;
            return capacity == 0 ? more : 0;
        }));
    }

    [Fact]
    public async Task OnePieceAtATimeDoesNotRetryOutstandingWriteOnClose()
    {
        var connection = new RadioConnection();
        var sending = connection.Link.SendAsync(new byte[40]);
        Assert.True(connection.TryWrite(out var first));
        Assert.Equal(20, first!.Data.Length);
        Assert.False(connection.TryWrite(out _));
        Assert.False(sending.IsCompleted);
        connection.Close();
        await Assert.ThrowsAsync<PhoneSignerLinkException>(() => sending.WaitAsync(Timeout));
        first.Complete(); // a late ATT completion cannot restart the stream
        Assert.False(connection.TryWrite(out _));
    }

    [Fact]
    public async Task WindowsServiceJoinsNotificationsAndWritesOnlyAfterSubscription()
    {
        var source = new SyntheticService();
        var central = new RadioCentral(new WindowsGattRadio(source));
        var established = new TaskCompletionSource<IPhoneSignerLink>(TaskCreationOptions.RunContinuationsAsynchronously);
        central.Connected += (link, _) => established.TrySetResult(link);
        try
        {
            Assert.Equal(0, source.Opens);
            central.Start();
            central.Start();
            var link = await established.Task.WaitAsync(Timeout);
            Assert.NotNull(source.Receive);
            var record = Enumerable.Range(0, 49).Select(i => (byte)i).ToArray();
            await link.SendAsync(record).WaitAsync(Timeout);
            Assert.Equal(new[] { 20, 20, 11 }, source.Pieces.Select(p => p.Length));
            Assert.Equal(PhoneSignerRecordStream.Frame(record), source.Pieces.SelectMany(p => p).ToArray());
            source.Receive!([0]);
            source.Receive([3, 41, 42]);
            source.Receive([43]);
            Assert.Equal(new byte[] { 41, 42, 43 }, await link.ReceiveAsync().WaitAsync(Timeout));
            source.Receive(new byte[513]);
            Assert.False(link.IsOpen);
            await Assert.ThrowsAsync<PhoneSignerLinkException>(() => link.ReceiveAsync().WaitAsync(Timeout));
            await source.Closed.Task.WaitAsync(Timeout);
            Assert.Equal(1, source.Opens);
        }
        finally { central.Stop(); }
    }

    [Fact]
    public async Task IgnoredPeerNeedsBackoffOrNewOfferAndStoppedSessionCannotReconnect()
    {
        var adapter = new CaptureRadio();
        var central = new RadioCentral(adapter);
        try
        {
            central.Start();
            var session = await adapter.Session.Task.WaitAsync(Timeout);
            Assert.True(session.Eligible("a"));
            session.Failed("a");
            Assert.False(session.Eligible("a"));
            Assert.True(session.Eligible("b"));
            central.Ignore("b", TimeSpan.FromMinutes(5));
            Assert.False(session.Eligible("b"));
            central.ResetBackoff();
            Assert.True(session.Eligible("a"));
            Assert.True(session.Eligible("b"));
            central.Stop();
            Assert.True(session.Token.IsCancellationRequested);
            Assert.False(session.Eligible("b"));
            Assert.Throws<OperationCanceledException>(() => session.Attach("b"));
        }
        finally { central.Stop(); }
    }

    private sealed class CaptureRadio : ILegacyRadio
    {
        internal readonly TaskCompletionSource<RadioSession> Session = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public void Run(RadioSession session)
        {
            Session.TrySetResult(session);
            session.Token.WaitHandle.WaitOne(Timeout);
        }
    }

    [Fact]
    public async Task UnauthorizedSourceNeverPublishesLinkOrOpensAnotherTransport()
    {
        var central = new RadioCentral(new WindowsGattRadio(new SyntheticService { Denied = true }));
        var status = new TaskCompletionSource<PhoneSignerAvailability>(TaskCreationOptions.RunContinuationsAsynchronously);
        int connections = 0;
        central.AvailabilityChanged += value =>
        {
            if (value != PhoneSignerAvailability.Ready) status.TrySetResult(value);
        };
        central.Connected += (_, _) => Interlocked.Increment(ref connections);
        try
        {
            central.Start();
            Assert.Equal(PhoneSignerAvailability.Unauthorized, await status.Task.WaitAsync(Timeout));
            Assert.Equal(0, connections);
        }
        finally { central.Stop(); }
    }

    private sealed class SyntheticService : IWindowsGattSource, IWindowsGattService
    {
        internal int Opens;
        internal bool Denied;
        internal readonly TaskCompletionSource Closed = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly List<byte[]> Pieces = [];
        internal Action<byte[]>? Receive;
        public bool HasRadio() => true;
        public IEnumerable<string> Services(CancellationToken token) => ["synthetic-service"];
        public IWindowsGattService Open(string path, CancellationToken token)
        {
            Interlocked.Increment(ref Opens);
            if (Denied) throw new UnauthorizedAccessException();
            return this;
        }
        public void Subscribe(Action<byte[]> receive) => Receive = receive;
        public void CheckSubscription() { }
        public void Write(byte[] value) => Pieces.Add(value);
        public void Dispose() => Closed.TrySetResult();
    }
}
