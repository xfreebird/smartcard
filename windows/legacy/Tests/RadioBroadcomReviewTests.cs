using System.Runtime.InteropServices;
using MoldSign.Core;

namespace MoldSign.Legacy.Tests;

// Native callback boundaries and completion identity are independent of a
// physical adapter. No Windows DLL, stack or radio is opened by these fixtures.
public sealed class RadioBroadcomReviewTests
{
    [Fact]
    public void ApplicationCallbackFailureClosesChannelWithoutUnwindingIntoDriver()
    {
        var api = new Fake();
        using var service = new BroadcomGattService(api, Fake.Address, CancellationToken.None);
        service.Subscribe(_ => throw new InvalidOperationException("synthetic callback failure"));
        service.CheckSubscription();

        uint result = uint.MaxValue;
        Assert.Null(Record.Exception(() => result = api.Notify([7])));
        Assert.Equal(0u, result);
        Assert.Throws<IOException>(() => service.Write([8]));
        Assert.Equal(0, api.ApplicationWrites);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void AccessDeniedInNativeWriteOrItsCompletionDoesNotAcknowledgeOrReplay(bool completion)
    {
        var api = new Fake { DeniedWrite = true, DenialInCompletion = completion };
        using var service = new BroadcomGattService(api, Fake.Address, CancellationToken.None);
        service.Subscribe(_ => { });
        service.CheckSubscription();

        Assert.Throws<UnauthorizedAccessException>(() => service.Write([7, 8]));
        Assert.Equal(1, api.ApplicationWrites);
    }

    [Fact]
    public void RegisterAccessDeniedDoesNotTryConnectingOrAnotherProvider()
    {
        var api = new Fake { DeniedRegister = true };
        using var service = new BroadcomGattService(api, Fake.Address, CancellationToken.None);
        Assert.Throws<UnauthorizedAccessException>(() => service.Subscribe(_ => { }));
        Assert.Equal(0, api.ConnectCalls);
        Assert.Equal(0, api.ApplicationWrites);
    }

    [Fact]
    public void TimedOutOperationKeepsBufferUntilItsOwnLateCompletionAndCannotAcknowledgeNextWrite()
    {
        using var first = new BroadcomOperation([1, 2]);
        using var second = new BroadcomOperation([3, 4]);
        Assert.NotEqual(first.Context, second.Context);
        Assert.Throws<IOException>(() => first.Wait(CancellationToken.None, 0));
        Assert.NotEqual(IntPtr.Zero, first.Buffer);
        Assert.Equal(new byte[] { 1, 2 }, BroadcomOperation.Copy(first.Buffer, 600));

        BroadcomOperation.Completed(first.Context, 0, IntPtr.Zero);
        Assert.Equal(IntPtr.Zero, first.Buffer);
        Assert.Throws<IOException>(() => second.Wait(CancellationToken.None, 0));
        Assert.NotEqual(IntPtr.Zero, second.Buffer);

        // A duplicate callback for the retired ID has no effect on the next
        // write, even if it reports an error or an invalid pointer.
        BroadcomOperation.Completed(first.Context, 5, new IntPtr(1));
        Assert.Throws<IOException>(() => second.Wait(CancellationToken.None, 0));
        BroadcomOperation.Completed(second.Context, 0, IntPtr.Zero);
        Assert.Empty(second.Wait(CancellationToken.None, 1000));
        Assert.Equal(IntPtr.Zero, second.Buffer);
    }

    [Fact]
    public void NotificationFromRetiredRegistrationCannotEnterNewChannel()
    {
        var oldApi = new Fake();
        int oldNotifications = 0;
        var old = new BroadcomGattService(oldApi, Fake.Address, CancellationToken.None);
        old.Subscribe(_ => oldNotifications++);
        old.Dispose();

        var newApi = new Fake();
        int newNotifications = 0;
        using var current = new BroadcomGattService(newApi, Fake.Address, CancellationToken.None);
        current.Subscribe(_ => newNotifications++);
        Assert.Equal(0u, oldApi.Notify([1]));
        Assert.Equal(0, oldNotifications);
        Assert.Equal(0, newNotifications);
        Assert.Equal(0u, newApi.Notify([2]));
        Assert.Equal(1, newNotifications);
        current.CheckSubscription();
    }

    private sealed class Fake : IBroadcomGattApi
    {
        internal const ulong Address = 0x010203040506;
        private static readonly Guid ServiceUuid = BroadcomGattNative.NativeGuid(PhoneGatt.Service);
        private static readonly Guid WriteUuid = BroadcomGattNative.NativeGuid(PhoneGatt.ToPhone);
        private static readonly Guid NotifyUuid = BroadcomGattNative.NativeGuid(PhoneGatt.ToComputer);
        private static readonly Guid Configuration = new("00002902-0000-1000-8000-00805F9B34FB");
        private BroadcomGattNative.ConnectCallback? _connected;
        private BroadcomGattNative.CompleteCallback? _completed;
        private BroadcomGattNative.RequestCallback? _requested;
        private IntPtr _context;
        internal bool DeniedRegister, DeniedWrite, DenialInCompletion;
        internal int ConnectCalls, ApplicationWrites;

        public uint Register(ulong address, BroadcomGattNative.ConnectCallback connected,
            BroadcomGattNative.CompleteCallback complete, BroadcomGattNative.RequestCallback request,
            IntPtr context, out IntPtr registration)
        {
            Assert.Equal(Address, address);
            _connected = connected;
            _completed = complete;
            _requested = request;
            _context = context;
            registration = DeniedRegister ? IntPtr.Zero : new IntPtr(1);
            return DeniedRegister ? 5u : 0;
        }

        public void Deregister(IntPtr registration) => Assert.Equal(new IntPtr(1), registration);

        public uint Connect(IntPtr registration, ulong address)
        {
            ConnectCalls++;
            var peer = Marshal.AllocHGlobal(8);
            try
            {
                Marshal.WriteInt64(peer, (long)address);
                _connected!(_context, peer, true);
            }
            finally { Marshal.FreeHGlobal(peer); }
            return 0;
        }

        public uint Service(ulong address, uint index, out Guid uuid, out ushort handle)
        {
            uuid = ServiceUuid;
            handle = 1;
            return index == 0 ? 0u : 259;
        }

        public uint Characteristic(ulong address, ushort service, uint index, out Guid uuid, out ushort handle)
        {
            Assert.Equal(1, service);
            uuid = index == 0 ? WriteUuid : NotifyUuid;
            handle = index == 0 ? (ushort)2 : (ushort)3;
            return index < 2 ? 0u : 259;
        }

        public uint Descriptor(ulong address, ushort service, ushort characteristic, uint index, out Guid uuid, out ushort handle)
        {
            Assert.Equal(1, service);
            Assert.Equal(3, characteristic);
            uuid = Configuration;
            handle = 4;
            return index == 0 ? 0u : 259;
        }

        public uint ReadConfiguration(IntPtr registration, ulong address, Guid service, Guid characteristic, Guid descriptor, IntPtr operation)
        {
            Assert.Equal(Configuration, descriptor);
            using var value = new NativeValue([1, 0]);
            _completed!(operation, 0, value.Pointer);
            return 997;
        }

        public uint WriteConfiguration(IntPtr registration, ulong address, Guid service, Guid characteristic, Guid descriptor, IntPtr value, IntPtr operation)
        {
            Assert.Equal(Configuration, descriptor);
            _completed!(operation, 0, IntPtr.Zero);
            return 997;
        }

        public uint Write(IntPtr registration, ulong address, Guid service, Guid characteristic, IntPtr value, IntPtr operation)
        {
            ApplicationWrites++;
            Assert.Equal(new byte[] { 7, 8 }, BroadcomOperation.Copy(value, 20));
            if (!DeniedWrite) throw new InvalidOperationException();
            if (!DenialInCompletion) return 5;
            _completed!(operation, 5, IntPtr.Zero);
            return 997;
        }

        internal uint Notify(byte[] data)
        {
            using var value = new NativeValue(data);
            var peer = Marshal.AllocHGlobal(8);
            var service = Marshal.AllocHGlobal(16);
            var characteristic = Marshal.AllocHGlobal(16);
            try
            {
                Marshal.WriteInt64(peer, (long)Address);
                Marshal.StructureToPtr(ServiceUuid, service, false);
                Marshal.StructureToPtr(NotifyUuid, characteristic, false);
                return _requested!(_context, peer, service, 0, characteristic, 0, IntPtr.Zero, 0, 3, value.Pointer);
            }
            finally
            {
                Marshal.FreeHGlobal(peer);
                Marshal.FreeHGlobal(service);
                Marshal.FreeHGlobal(characteristic);
            }
        }
    }

    private sealed class NativeValue : IDisposable
    {
        internal IntPtr Pointer { get; } = Marshal.AllocHGlobal(602);
        internal NativeValue(byte[] data)
        {
            Marshal.Copy(new byte[602], 0, Pointer, 602);
            Marshal.WriteInt16(Pointer, (short)data.Length);
            Marshal.Copy(data, 0, IntPtr.Add(Pointer, 2), data.Length);
        }
        public void Dispose() => Marshal.FreeHGlobal(Pointer);
    }
}
