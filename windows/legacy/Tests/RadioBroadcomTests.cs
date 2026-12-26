using System.Runtime.InteropServices;

namespace MoldSign.Core.Tests;

public sealed class RadioBroadcomTests
{
    private static readonly Guid Service = new("9BBA8864-5599-BB2F-FF46-A41B63FC9EC1");
    private static readonly Guid Notify = new("69157B08-425C-9C3F-3D40-A559F3A48C00");
    private static readonly Guid Write = new("EEC4552F-3913-9CE7-964A-53522E56D91C");
    private static readonly Guid Cccd = new("00002902-0000-1000-8000-00805F9B34FB");
    private const ulong Address = 0x010203040506;

    private sealed class Fake : IBroadcomGattApi
    {
        internal BroadcomGattNative.ConnectCallback? Connected;
        internal BroadcomGattNative.CompleteCallback? Completed;
        internal BroadcomGattNative.RequestCallback? Requested;
        internal IntPtr Context, Held;
        internal bool DuplicateService, MissingConfig, HoldWrites;
        internal uint SubscriptionStatus, WriteStatus;
        internal int Writes, Deregistrations;
        internal readonly List<byte[]> Configurations = new();
        internal readonly TaskCompletionSource Writing = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public uint Register(ulong address, BroadcomGattNative.ConnectCallback connected, BroadcomGattNative.CompleteCallback complete,
            BroadcomGattNative.RequestCallback request, IntPtr context, out IntPtr registration)
        {
            Assert.Equal(Address, address);
            Connected = connected; Completed = complete; Requested = request; Context = context;
            registration = new IntPtr(123);
            return 0;
        }
        public void Deregister(IntPtr registration) { Assert.Equal(new IntPtr(123), registration); Deregistrations++; }
        public uint Connect(IntPtr registration, ulong address)
        {
            WithAddress(peer => Connected!(Context, peer, true));
            return 0;
        }
        public uint Service(ulong address, uint index, out Guid uuid, out ushort handle)
        {
            uuid = index == 0 ? new Guid("00001800-0000-1000-8000-00805F9B34FB") : RadioBroadcomTests.Service;
            handle = (ushort)(index == 0 ? 10 : index == 1 ? 200 : 250);
            return index < (DuplicateService ? 3u : 2u) ? 0u : 259u;
        }
        public uint Characteristic(ulong address, ushort service, uint index, out Guid uuid, out ushort handle)
        {
            Assert.Equal(200, service);
            uuid = index == 0 ? Notify : RadioBroadcomTests.Write;
            handle = (ushort)(index == 0 ? 350 : 300);
            return index < 2 ? 0u : 259u;
        }
        public uint Descriptor(ulong address, ushort service, ushort characteristic, uint index, out Guid uuid, out ushort handle)
        {
            Assert.Equal(200, service); Assert.Equal(350, characteristic);
            uuid = MissingConfig ? new Guid("00002901-0000-1000-8000-00805F9B34FB") : Cccd;
            handle = 400;
            return index < 1 ? 0u : 259u;
        }
        public uint ReadConfiguration(IntPtr registration, ulong address, Guid service, Guid characteristic, Guid descriptor, IntPtr operation)
        {
            Assert.Equal(RadioBroadcomTests.Service, service); Assert.Equal(Notify, characteristic); Assert.Equal(Cccd, descriptor);
            using var data = new Value([1, 0]);
            Completed!(operation, 0, data.Pointer);
            return 0;
        }
        public uint WriteConfiguration(IntPtr registration, ulong address, Guid service, Guid characteristic, Guid descriptor, IntPtr value, IntPtr operation)
        {
            Assert.Equal(RadioBroadcomTests.Service, service); Assert.Equal(Notify, characteristic); Assert.Equal(Cccd, descriptor);
            Configurations.Add(BroadcomOperation.Copy(value, 2));
            Completed!(operation, SubscriptionStatus, IntPtr.Zero);
            return 0;
        }
        public uint Write(IntPtr registration, ulong address, Guid service, Guid characteristic, IntPtr value, IntPtr operation)
        {
            Assert.Equal(RadioBroadcomTests.Service, service); Assert.Equal(RadioBroadcomTests.Write, characteristic);
            Assert.InRange(BroadcomOperation.Copy(value, 20).Length, 1, 20);
            Writes++;
            if (HoldWrites) { Held = operation; Writing.TrySetResult(); } else Completed!(operation, WriteStatus, IntPtr.Zero);
            return 0;
        }
        internal void Notification(byte[] bytes, int operation = 3, Guid? service = null)
        {
            using var value = new Value(bytes);
            var pointers = Marshal.AllocHGlobal(32);
            try
            {
                Marshal.StructureToPtr(service ?? RadioBroadcomTests.Service, pointers, false);
                Marshal.StructureToPtr(Notify, IntPtr.Add(pointers, 16), false);
                WithAddress(peer => Assert.Equal(0u, Requested!(Context, peer, pointers, 0, IntPtr.Add(pointers, 16), 0, IntPtr.Zero, 0, operation, value.Pointer)));
            }
            finally { Marshal.FreeHGlobal(pointers); }
        }
        internal void Disconnect() => WithAddress(peer => Connected!(Context, peer, false));
        private static void WithAddress(Action<IntPtr> callback)
        {
            var peer = Marshal.AllocHGlobal(8);
            try { Marshal.WriteInt64(peer, (long)Address); callback(peer); }
            finally { Marshal.FreeHGlobal(peer); }
        }
    }

    private sealed class Value : IDisposable
    {
        internal IntPtr Pointer { get; } = Marshal.AllocHGlobal(602);
        internal Value(byte[] data)
        {
            Assert.InRange(data.Length, 0, 600);
            Marshal.WriteInt16(Pointer, (short)data.Length);
            Marshal.Copy(data, 0, IntPtr.Add(Pointer, 2), data.Length);
        }
        public void Dispose() => Marshal.FreeHGlobal(Pointer);
    }

    [Fact]
    public void ABI_uses_32bit_DWORD_Cdecl_callbacks_602byte_values_and_native_radio_alignment()
    {
        Assert.Equal(602, Marshal.SizeOf<BroadcomGattValue>());
        Assert.Equal(2, (int)Marshal.OffsetOf<BroadcomGattValue>(nameof(BroadcomGattValue.Data)));
        Assert.Equal(520, Marshal.SizeOf<BroadcomRadioInfo>());
        Assert.Equal(8, (int)Marshal.OffsetOf<BroadcomRadioInfo>(nameof(BroadcomRadioInfo.Address)));
        Assert.Equal(518, (int)Marshal.OffsetOf<BroadcomRadioInfo>(nameof(BroadcomRadioInfo.Manufacturer)));
        foreach (var callback in new[] { typeof(BroadcomGattNative.ConnectCallback), typeof(BroadcomGattNative.CompleteCallback), typeof(BroadcomGattNative.RequestCallback) })
            Assert.Equal(CallingConvention.Cdecl, callback.GetCustomAttributes(typeof(UnmanagedFunctionPointerAttribute), false).Cast<UnmanagedFunctionPointerAttribute>().Single().CallingConvention);
        Assert.Equal(typeof(uint), typeof(BroadcomGattNative.RequestCallback).GetMethod("Invoke")!.ReturnType);
    }

    [Fact]
    public void Custom_UUID_native_memory_and_BTHENUM_text_have_distinct_golden_values()
    {
        Assert.Equal(Service, BroadcomGattNative.NativeGuid(PhoneGatt.Service));
        Assert.Equal(Write, BroadcomGattNative.NativeGuid(PhoneGatt.ToPhone));
        Assert.Equal(Notify, BroadcomGattNative.NativeGuid(PhoneGatt.ToComputer));
        Assert.Equal(Convert.FromHexString("6488BA9B99552FBBFF46A41B63FC9EC1"), BroadcomGattNative.NativeGuid(PhoneGatt.Service).ToByteArray());
        Assert.Equal(new Guid("6488BA9B-9955-2FBB-FF46-A41B63FC9EC1"), BroadcomGattNative.InstanceGuid(PhoneGatt.Service));
    }

    [Fact]
    public void Discovery_accepts_only_the_phone_service_association_and_exact_address()
    {
        const string id = @"BTHENUM\{6488BA9B-9955-2FBB-FF46-A41B63FC9EC1}_LOCALMFG&000F\8&ABCD&0&010203040506_C00000000";
        Assert.True(BroadcomGattSource.TryAddress(id, out var address)); Assert.Equal(Address, address);
        Assert.True(BroadcomGattSource.TryAddress(id.ToLowerInvariant(), out _));
        foreach (var wrong in new[] { id.Replace("6488BA9B", "9BBA8864"), id.Replace("BTHENUM", "BTHLEDEVICE"),
                     id.Replace("010203040506", "01020304050"), id.Replace("010203040506", "000000000000"), id + new string('A', 1024) })
            Assert.False(BroadcomGattSource.TryAddress(wrong, out _));
    }

    [Fact]
    public void Subscription_uses_the_notify_CCCD_acknowledged_writes_and_closes_without_replay()
    {
        var api = new Fake(); var received = new List<byte[]>();
        using (var service = new BroadcomGattService(api, Address, default))
        {
            service.Subscribe(received.Add); service.CheckSubscription();
            Assert.Equal(new byte[] { 1, 0 }, Assert.Single(api.Configurations));
            service.Write(new byte[20]);
            api.Notification([1, 2, 3]); api.Notification([4]);
            Assert.Equal(2, received.Count); Assert.Equal(new byte[] { 1, 2, 3 }, received[0]); Assert.Equal(new byte[] { 4 }, received[1]);
            Assert.Throws<IOException>(() => service.Write(new byte[21]));
            Assert.Equal(1, api.Writes);
        }
        Assert.Equal(new byte[] { 0, 0 }, api.Configurations[1]); Assert.Equal(1, api.Deregistrations);
        api.Notification([6]); Assert.Equal(2, received.Count);
    }

    [Fact]
    public void Rejected_write_closes_the_channel_without_resending_application_data()
    {
        var api = new Fake { WriteStatus = 13 }; var received = new List<byte[]>();
        using var service = new BroadcomGattService(api, Address, default);
        service.Subscribe(received.Add);
        Assert.Throws<IOException>(() => service.Write([5]));
        Assert.Empty(Assert.Single(received));
        Assert.Throws<IOException>(() => service.Write([5]));
        Assert.Equal(1, api.Writes);
    }

    [Fact]
    public void Duplicated_service_missing_notify_CCCD_and_subscription_denial_prevent_writes()
    {
        foreach (var api in new[] { new Fake { DuplicateService = true }, new Fake { MissingConfig = true }, new Fake { SubscriptionStatus = 13 } })
        {
            using var service = new BroadcomGattService(api, Address, default);
            Assert.Throws<IOException>(() => service.Subscribe(_ => { }));
            Assert.Throws<IOException>(() => service.Write([1]));
            Assert.Equal(0, api.Writes);
        }
    }

    [Fact]
    public void Malformed_notification_or_disconnect_fails_the_stream()
    {
        foreach (bool disconnect in new[] { false, true })
        {
            var api = new Fake(); var received = new List<byte[]>();
            using var service = new BroadcomGattService(api, Address, default);
            service.Subscribe(received.Add);
            if (disconnect) api.Disconnect(); else api.Notification(new byte[513]);
            Assert.Empty(Assert.Single(received));
            Assert.Throws<IOException>(() => service.Write([1]));
            api.Notification([2]); Assert.Single(received);
        }
    }

    [Fact]
    public async Task Adapter_acceptance_waits_for_ATT_completion_and_cancellation_never_replays()
    {
        var api = new Fake { HoldWrites = true };
        using var stop = new CancellationTokenSource();
        using var service = new BroadcomGattService(api, Address, stop.Token);
        service.Subscribe(_ => { });
        // service.Write blocks until ATT completion, so it gets a dedicated thread instead of a shared
        // thread-pool worker, and the test awaits the fake's signal rather than blocking its own worker.
        var writing = Task.Factory.StartNew(() => service.Write([42]), CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
        await api.Writing.Task.WaitAsync(TimeSpan.FromMilliseconds(2000)); Assert.False(writing.IsCompleted);
        stop.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(async () => await writing);
        api.Completed!(api.Held, 0, IntPtr.Zero); // Late completion retires its old buffer.
        Assert.ThrowsAny<OperationCanceledException>(() => service.Write([42]));
        Assert.Equal(1, api.Writes);
    }

    [Fact]
    public void Vendor_loader_requires_an_absolute_protected_installation_location()
    {
        Assert.True(BroadcomInstalledLibrary.IsBeneath(@"C:\Program Files\WIDCOMM\Bluetooth Software\BtwLeApi.dll", @"C:\Program Files"));
        foreach (var bad in new[] { @"C:\Program FilesBad\BtwLeApi.dll", @"C:\Program Files\..\BtwLeApi.dll", @"\\server\share\BtwLeApi.dll", @"BtwLeApi.dll", @"C:\Program Files\BtwLeApi.dll:extra" })
            Assert.False(BroadcomInstalledLibrary.IsBeneath(bad, @"C:\Program Files"));
        int loads = 0;
        _ = new BroadcomGattSource(() => { loads++; throw new PlatformNotSupportedException(); });
        Assert.Equal(0, loads);
    }
}
