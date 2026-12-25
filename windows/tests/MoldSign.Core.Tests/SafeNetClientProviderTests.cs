using System.Runtime.InteropServices;
using System.Text;

namespace MoldSign.Core.Tests;

/// <summary>In-memory Cryptoki function table. No DLL is loaded and no physical reader is accessed.</summary>
public sealed class SafeNetClientProviderTests
{
    private const string Reader = "SafeNet Token JC 0";
    private const string TestPin = "Unit-test!";
    private static byte[] Info => DigestInfo.Sha256("test only"u8);

    [Fact]
    public void Public_discovery_and_signing_reopen_the_exact_slot_and_link_the_selected_certificate_by_binary_id()
    {
        using var module = new Module();
        var provider = module.Provider;
        var certificates = provider.Certificates(Reader);
        Assert.Equal(2, certificates.Count);
        Assert.Equal(0, module.Logins);
        Assert.Equal(0, module.Logouts);
        Assert.Equal(1, module.Closes);
        Assert.Equal(1, module.Finalizes);
        var signature = provider.Sign(Info, certificates[1], TestPin, Reader);
        Assert.Equal(256, signature.Length);
        Assert.Equal(1, module.Logins);
        Assert.Equal(1, module.Signs);
        Assert.Equal(1, module.Logouts);
        Assert.Equal(2, module.Closes);
        Assert.Equal(2, module.Finalizes);
        Assert.Equal(3, module.EndSearches);
    }

    [Theory]
    [InlineData("wrong reader")]
    [InlineData("ambiguous")]
    [InlineData("slot count changed")]
    [InlineData("public session required")]
    [InlineData("different certificate")]
    [InlineData("duplicate certificate")]
    [InlineData("duplicate id")]
    [InlineData("different model")]
    [InlineData("different vendor")]
    [InlineData("serial changed")]
    [InlineData("missing serial")]
    [InlineData("no signing mechanism")]
    [InlineData("locked")]
    [InlineData("last try")]
    [InlineData("protected login")]
    [InlineData("bad pin")]
    [InlineData("bad digest")]
    [InlineData("invalid length")]
    [InlineData("shared module")]
    public void Refuse_before_login(string scenario)
    {
        using var module = new Module { Scenario = scenario };
        var reader = scenario == "wrong reader" ? "SafeNet Token JC" : Reader;
        byte[] cert = scenario == "different certificate" ? [7] : [2];
        var pin = scenario == "bad pin" ? "a\u0000bcdef" : TestPin;
        var digest = scenario == "bad digest" ? new byte[32] : Info;
        var error = Assert.Throws<CardException>(() => module.Provider.Sign(digest, cert, pin, reader));
        Assert.DoesNotContain(TestPin, error.Message);
        Assert.Equal(0, module.Logins + module.Logouts + module.Signs);
        Assert.Equal(module.Opens, module.Closes);
        Assert.Equal(module.Initializes, module.Finalizes);
    }

    [Theory]
    [InlineData(0xA0, CardErrorKind.WrongPin)]
    [InlineData(0xA4, CardErrorKind.PinBlocked)]
    [InlineData(0x100, CardErrorKind.UnsupportedToken)] // CKR_USER_ALREADY_LOGGED_IN
    [InlineData(0x30, CardErrorKind.CardNotResponding)]
    public void Failed_login_never_retries_signs_or_logs_out_another_session(int result, CardErrorKind kind)
    {
        using var module = new Module { LoginResult = (uint)result };
        var error = Assert.Throws<CardException>(() => module.Provider.Sign(Info, [2], TestPin, Reader));
        Assert.Equal(kind, error.Kind);
        if (kind == CardErrorKind.WrongPin) Assert.Null(error.RemainingAttempts);
        if (kind == CardErrorKind.PinBlocked) Assert.Equal(0, error.RemainingAttempts);
        Assert.Equal(1, module.Logins);
        Assert.Equal(0, module.Logouts + module.Signs);
        Assert.Equal(1, module.Closes);
        Assert.Equal(1, module.Finalizes);
    }

    [Theory]
    [InlineData("duplicate key", 0)]
    [InlineData("missing key", 0)]
    [InlineData("wrong type", 0)]
    [InlineData("cannot sign", 0)]
    [InlineData("sign failed", 1)]
    [InlineData("logout failed", 1)]
    public void Every_failure_after_login_attempts_logout_and_closes_once(string scenario, int signs)
    {
        using var module = new Module { Scenario = scenario };
        Assert.Throws<CardException>(() => module.Provider.Sign(Info, [2], TestPin, Reader));
        Assert.Equal(1, module.Logins);
        Assert.Equal(signs, module.Signs);
        Assert.Equal(1, module.Logouts);
        Assert.Equal(1, module.Closes);
        Assert.Equal(1, module.Finalizes);
    }

    private sealed class Module : IDisposable
    {
        internal string Scenario { get; init; } = "";
        internal uint LoginResult { get; init; }
        internal int Initializes, Finalizes, Opens, Closes, Logins, Logouts, Signs, EndSearches;
        internal SafeNetClientProvider Provider => new(_table);
        private readonly nint _table = Marshal.AllocHGlobal(2 + 44 * IntPtr.Size);
        private readonly List<Delegate> _callbacks = [];
        private readonly Queue<int> _matches = [];
        private bool _loggedIn;
        private int _tokenQueries;

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Global(nint reserved);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint SlotList(byte present, nint slots, nint count);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Query(uint id, nint value);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Mechanism(uint slot, uint type, nint data);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Open(uint slot, uint flags, nint app, nint notify, nint session);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Simple(uint session);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Login(uint session, uint user, nint pin, uint length);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Read(uint session, uint obj, nint attr, uint count);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Init(uint session, nint pointer, uint value);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Find(uint session, nint obj, uint max, nint count);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate uint Sign(uint session, nint data, uint length, nint signature, nint size);

        private void Register<T>(int index, T function) where T : Delegate
        {
            _callbacks.Add(function);
            Marshal.WriteIntPtr(_table, 2 + index * IntPtr.Size, Marshal.GetFunctionPointerForDelegate(function));
        }

        internal Module()
        {
            Marshal.WriteByte(_table, 2);
            Marshal.WriteByte(_table, 1, 40);
            Register<Global>(0, _ => { if (Scenario == "shared module") return 0x191; Initializes++; return 0; });
            Register<Global>(1, _ => { Finalizes++; return 0; });
            Register<SlotList>(4, (present, slots, count) =>
            {
                if (present != 1) return 5;
                Marshal.WriteInt32(count, Scenario == "slot count changed" && slots == 0 ? 3 : 2);
                if (slots != 0) Marshal.Copy(new[] { 41, 42 }, 0, slots, 2);
                return 0;
            });
            Register<Query>(5, (slot, data) =>
            {
                var name = slot == 42 || Scenario == "ambiguous" ? Reader : Reader + "1";
                Marshal.Copy(Encoding.UTF8.GetBytes(name.PadRight(64)), 0, data, 64);
                Marshal.WriteInt32(data, 96, 5);
                return 0;
            });
            Register<Query>(6, (_, data) =>
            {
                var manufacturer = Scenario == "different vendor" ? "Other" : "SafeNet, Inc.";
                var model = Scenario == "different model" ? "Other" : "eToken 5110";
                var serial = Scenario == "serial changed" && _tokenQueries != 0 ? "test 2" : "test 1";
                _tokenQueries++;
                Marshal.Copy(Encoding.ASCII.GetBytes(manufacturer.PadRight(32)), 0, data + 32, 32);
                Marshal.Copy(Encoding.ASCII.GetBytes(model.PadRight(16)), 0, data + 64, 16);
                if (Scenario != "missing serial")
                    Marshal.Copy(Encoding.ASCII.GetBytes(serial.PadRight(16)), 0, data + 80, 16);
                var flags = Scenario switch { "locked" => 0x40000, "last try" => 0x20000, "protected login" => 0x100, _ => 0 };
                Marshal.WriteInt32(data, 96, 0x40C | flags);
                Marshal.WriteInt32(data, 116, 64);
                Marshal.WriteInt32(data, 120, 4);
                return 0;
            });
            Register<Mechanism>(8, (slot, type, data) =>
            {
                if (slot != 42 || type != 1) return 5;
                Marshal.WriteInt32(data, 8, Scenario == "no signing mechanism" ? 0 : 0x800);
                return 0;
            });
            Register<Open>(12, (slot, flags, _, _, handle) =>
            {
                if (slot != 42 || flags != 4) return 5;
                Opens++;
                Marshal.WriteInt32(handle, 123);
                return 0;
            });
            Register<Simple>(13, _ => { Closes++; return 0; });
            Register<Query>(15, (session, data) =>
            {
                if (session != 123) return 5;
                Marshal.WriteInt32(data, 42);
                Marshal.WriteInt32(data, 4, _loggedIn || Scenario == "public session required" ? 1 : 0);
                Marshal.WriteInt32(data, 8, 4);
                return 0;
            });
            Register<Login>(18, (_, role, data, length) =>
            {
                Logins++;
                if (role != 1 || Marshal.PtrToStringAnsi(data, (int)length) != TestPin) return 5;
                _loggedIn = LoginResult == 0;
                return LoginResult;
            });
            Register<Simple>(19, _ => { Logouts++; _loggedIn = false; return Scenario == "logout failed" ? 5u : 0u; });
            Register<Read>(24, (_, obj, attr, _) =>
            {
                byte[] value = Marshal.ReadInt32(attr) switch
                {
                    0x11 => [Scenario == "duplicate certificate" ? (byte)2 : (byte)obj],
                    0x102 => [0, Scenario == "duplicate id" ? (byte)2 : (byte)obj],
                    0x100 => BitConverter.GetBytes(Scenario == "wrong type" ? 3 : 0),
                    2 => [1],
                    0x108 => [Scenario == "cannot sign" ? (byte)0 : (byte)1],
                    _ => [],
                };
                if (value.Length > Marshal.ReadInt32(attr, 4 + IntPtr.Size)) return 5;
                Marshal.Copy(value, 0, Marshal.ReadIntPtr(attr, 4), value.Length);
                Marshal.WriteInt32(attr, 4 + IntPtr.Size, Scenario == "invalid length" ? -1 : value.Length);
                return 0;
            });
            Register<Init>(26, (_, attrs, count) =>
            {
                var kind = Marshal.ReadInt32(Marshal.ReadIntPtr(attrs, 4));
                if (!_loggedIn && kind == 1 && count == 4)
                {
                    _matches.Enqueue(1);
                    _matches.Enqueue(2);
                }
                else if (_loggedIn && kind == 3 && count == 3)
                {
                    var id = attrs + 2 * (8 + IntPtr.Size);
                    var data = Marshal.ReadIntPtr(id, 4);
                    if (Marshal.ReadInt32(id) != 0x102 || Marshal.ReadInt32(id, 4 + IntPtr.Size) != 2 ||
                        Marshal.ReadByte(data) != 0 || Marshal.ReadByte(data, 1) != 2) return 5;
                    if (Scenario != "missing key") _matches.Enqueue(73);
                    if (Scenario == "duplicate key") _matches.Enqueue(74);
                }
                else return 5;
                return 0;
            });
            Register<Find>(27, (_, obj, _, count) =>
            {
                Marshal.WriteInt32(count, _matches.Count == 0 ? 0 : 1);
                if (_matches.TryDequeue(out var match)) Marshal.WriteInt32(obj, match);
                return 0;
            });
            Register<Simple>(28, _ => { EndSearches++; return 0; });
            Register<Init>(42, (_, mechanism, key) =>
                _loggedIn && key == 73 && Marshal.ReadInt32(mechanism) == 1 ? 0u : 5u);
            Register<Sign>(43, (_, data, length, output, size) =>
            {
                Signs++;
                if (output == 0 || length != Info.Length || Scenario == "sign failed") return 5;
                var received = new byte[length];
                Marshal.Copy(data, received, 0, received.Length);
                if (!received.AsSpan().SequenceEqual(Info)) return 5;
                Marshal.WriteInt32(size, 256);
                return 0;
            });
        }

        public void Dispose()
        {
            Marshal.FreeHGlobal(_table);
            GC.KeepAlive(_callbacks);
        }
    }
}
