using System.Runtime.InteropServices;
using System.Text;
using System.Security.Cryptography;
using static MoldSign.Core.SafeNetClientProvider.Cryptoki;

namespace MoldSign.Core.Tests;

/// <summary>
/// In-memory Cryptoki table. Only the callback types are shared, since the CLR recovers the original
/// delegate for a managed function pointer. Table indices and packed buffers model the Windows ABI here.
/// </summary>
public sealed class SafeNetClientProviderTests
{
    private const string Reader = "SafeNet Token JC 0";
    private const string TestPin = "Unit-test!";
    private static byte[] Info => DigestInfo.Sha256("test only"u8);
    private static byte[] TestSerial => Encoding.ASCII.GetBytes("test 1".PadRight(16));
    private static byte[] MpassInfo => [.. Hex.Decode("3021300906052B0E03021A05000414"), .. SHA1.HashData("test only"u8)];

    [Fact]
    public void Explicit_MPass_provider_uses_only_the_prepared_binary_key_id_and_one_manual_login_sign()
    {
        using var module = new Module { Mpass = true };
        var provider = module.MpassProvider;
        using var selected = provider.MpassBinding(module.ReaderName, module.Certificate(2));
        Assert.Equal(0, module.Logins);
        var signature = provider.SignMpassOnce(selected, MpassInfo, "0000", () => { });
        Assert.Equal(module.Signature, signature);
        Assert.Equal(1, module.Logins);
        Assert.Equal(1, module.Signs);
        Assert.Equal(1, module.Logouts);
        Assert.Throws<CardException>(() => provider.Sign(Info, module.Certificate(2), "0000", module.ReaderName, selected.Serial));
        Assert.Throws<CardException>(() => provider.SignMpassOnce(selected, Info, "0000", () => { }));
        Assert.Equal(1, module.Logins);
    }

    [Fact]
    public void MPass_provider_rejects_key_id_swap_or_revoked_manual_authority_before_login()
    {
        using var module = new Module { Mpass = true };
        var provider = module.MpassProvider;
        using var selected = provider.MpassBinding(module.ReaderName, module.Certificate(2));
        using var changed = new MpassSacProviderBinding(selected.Reader, selected.Certificate, selected.Serial, [9]);
        Assert.Throws<CardException>(() => provider.SignMpassOnce(changed, MpassInfo, "0000", () => { }));
        Assert.Throws<OperationCanceledException>(() => provider.SignMpassOnce(selected, MpassInfo, "0000", () => throw new OperationCanceledException()));
        Assert.Equal(0, module.Logins + module.Signs);
    }

    [Fact]
    public void MPass_low_provider_attempts_block_initial_discovery_before_a_session_or_PIN_dispatch()
    {
        using var module = new Module { Mpass = true, LowAtQuery = 1 };
        var error = Assert.Throws<CardException>(() => module.MpassProvider.MpassBinding(module.ReaderName, module.Certificate(2)));
        Assert.Equal(CardErrorKind.TokenPinAttemptsLow, error.Kind);
        Assert.Equal(MpassSacOperation.LowAttempts, error.Message);
        Assert.Equal(0, module.Opens + module.Logins + module.Signs);
        Assert.Equal(1, module.Finalizes);
    }

    [Fact]
    public void MPass_low_provider_attempts_on_the_final_recheck_block_C_Login()
    {
        using var module = new Module { Mpass = true };
        var provider = module.MpassProvider;
        using var prepared = provider.MpassBinding(module.ReaderName, module.Certificate(2));
        module.LowAtQuery = module.TokenQueries + 2; // New session read, then Login's RecheckPublicToken.
        var pinBoundaryVisits = 0;
        var error = Assert.Throws<CardException>(() => provider.SignMpassOnce(prepared, MpassInfo, "0000", () => pinBoundaryVisits++));
        Assert.Equal(CardErrorKind.TokenPinAttemptsLow, error.Kind);
        Assert.Equal(module.LowAtQuery, module.TokenQueries);
        Assert.Equal(0, module.Logins + module.Signs + pinBoundaryVisits);
        Assert.Equal(2, module.Opens);
        Assert.Equal(2, module.Closes);
    }

    [Fact]
    public void Low_count_flag_does_not_change_the_existing_non_MPass_client_policy()
    {
        using var module = new Module { LowAtQuery = 1 };
        var provider = module.Provider;
        using var prepared = provider.Certificates(module.ReaderName);
        Assert.Equal(module.Signature, provider.Sign(Info, prepared.Certificates[1], module.ExpectedPin, module.ReaderName, prepared.Serial));
        Assert.Equal(1, module.Logins);
        Assert.Equal(1, module.Signs);
    }

    [Theory]
    [InlineData(1, true)]
    [InlineData(2, false)]
    [InlineData(3, false)]
    public void Incompatible_or_incomplete_function_table_is_rejected_before_initialization(int major, bool hasSign)
    {
        using var module = new Module((byte)major, hasSign);
        var error = Assert.Throws<CardException>(() => module.Provider.Certificates(Reader));
        Assert.Equal(CardErrorKind.UnsupportedToken, error.Kind);
        Assert.Equal(0, module.Initializes + module.Opens + module.Logins + module.Finalizes);
    }

    [Theory]
    [InlineData(TokenFamily.EPass2003)]
    [InlineData(TokenFamily.IdPrime)]
    public void Native_families_have_no_installed_client_fallback(TokenFamily family) =>
        Assert.Throws<ArgumentOutOfRangeException>(() => new SafeNetClientProvider(family));

    [Theory]
    [InlineData(TokenFamily.SafeNetJava, "eTPKCS11.dll")]
    [InlineData(TokenFamily.CryptoMate64, "acospkcs11.dll")]
    public void Public_discovery_and_signing_reopen_the_exact_slot_and_link_the_selected_certificate_by_binary_id(
        TokenFamily family, string moduleName)
    {
        using var module = new Module { Family = family };
        var provider = module.Provider;
        Assert.Equal(moduleName, provider.ModuleName);
        using var discovery = provider.Certificates(module.ReaderName);
        var certificates = discovery.Certificates;
        Assert.Equal(TestSerial, discovery.Serial);
        Assert.Equal(2, certificates.Count);
        Assert.Equal(0, module.Logins);
        Assert.Equal(0, module.Logouts);
        Assert.Equal(1, module.Closes);
        Assert.Equal(1, module.Finalizes);
        var signature = provider.Sign(Info, certificates[1], module.ExpectedPin, module.ReaderName, discovery.Serial);
        Assert.Equal(module.Signature, signature);
        Assert.Equal(1, module.Logins);
        Assert.Equal(1, module.Signs);
        Assert.Equal(1, module.Logouts);
        Assert.Equal(2, module.Closes);
        Assert.Equal(2, module.Finalizes);
        Assert.Equal(3, module.EndSearches);
    }

    [Theory]
    [InlineData(TokenFamily.SafeNetJava)]
    [InlineData(TokenFamily.CryptoMate64)]
    public void Same_reader_and_certificate_on_another_token_cannot_receive_the_selected_pin(TokenFamily family)
    {
        using var module = new Module { Family = family, TokenSerial = "device-number-01" };
        var provider = module.Provider;
        using var selected = provider.Certificates(module.ReaderName);
        module.TokenSerial = "device-number-02";
        using var replacement = provider.Certificates(module.ReaderName);
        Assert.Equal(selected.Certificates[1], replacement.Certificates[1]);
        Assert.NotEqual(selected.Serial, replacement.Serial);
        var error = Assert.Throws<CardException>(() => provider.Sign(Info, selected.Certificates[1],
            module.ExpectedPin, module.ReaderName, selected.Serial));
        Assert.Equal(CardErrorKind.CardChanged, error.Kind);
        Assert.DoesNotContain("device-number", error.Message);
        Assert.Equal(0, module.Logins + module.Signs + module.Logouts);
        Assert.Equal(3, module.Closes);
        Assert.Equal(3, module.Finalizes);
    }

    [Theory]
    [InlineData(TokenFamily.SafeNetJava)]
    [InlineData(TokenFamily.CryptoMate64)]
    public void Discovery_does_not_mix_certificates_and_serial_from_different_tokens(TokenFamily family)
    {
        using var module = new Module { Family = family, Scenario = "serial changed" };
        var error = Assert.Throws<CardException>(() => module.Provider.Certificates(module.ReaderName));
        Assert.Equal(CardErrorKind.CardChanged, error.Kind);
        Assert.Equal(0, module.Logins + module.Signs);
        Assert.Equal(1, module.Closes);
        Assert.Equal(1, module.Finalizes);
    }

    [Fact]
    public void Disposing_discovery_clears_only_its_own_serial_copy()
    {
        var source = TestSerial;
        byte[] snapshot;
        using (var discovery = new ClientCertificates([], source))
        {
            snapshot = discovery.Serial;
            Assert.Equal(source, snapshot);
        }
        Assert.Equal(new byte[16], snapshot);
        Assert.Equal(TestSerial, source);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(15)]
    [InlineData(17)]
    public void Signing_requires_the_complete_serial_before_loading_the_client(int length)
    {
        using var module = new Module();
        var error = Assert.Throws<CardException>(() => module.Provider.Sign(Info, [2], TestPin, Reader, new byte[length]));
        Assert.Equal(CardErrorKind.CardChanged, error.Kind);
        Assert.Equal(0, module.Initializes + module.Logins);
    }

    [Theory]
    [InlineData(TokenFamily.SafeNetJava)]
    [InlineData(TokenFamily.CryptoMate64)]
    public void Matching_reader_does_not_authorize_a_token_from_another_family(TokenFamily family)
    {
        using var module = new Module { Family = family, Scenario = "foreign token" };
        var error = Assert.Throws<CardException>(() => module.Provider.Certificates(module.ReaderName));
        Assert.Equal(CardErrorKind.UnsupportedToken, error.Kind);
        Assert.Equal(0, module.Opens + module.Logins + module.Signs);
        Assert.Equal(1, module.Finalizes);
    }

    [Theory]
    [InlineData("ACS CCID USB Reader 0")]
    [InlineData("ACS CryptoMate (T2) 0")]
    [InlineData("ACS CryptoMate64")]
    [InlineData("ACS CryptoMate64 0 extra")]
    [InlineData("Other ACS CryptoMate64 0")]
    [InlineData("ACS CryptoMate64 +1")]
    [InlineData("ACS CryptoMate64 ０")]
    public void CryptoMate_requires_the_integrated_reader_before_loading_the_client(string reader)
    {
        using var module = new Module { Family = TokenFamily.CryptoMate64 };
        var error = Assert.Throws<CardException>(() => module.Provider.Certificates(reader));
        Assert.Equal(CardErrorKind.UnsupportedToken, error.Kind);
        Assert.Equal(0, module.Initializes + module.Opens + module.Logins + module.Signs);
    }

    [Theory]
    [InlineData("wrong reader", CardErrorKind.CardChanged)]
    [InlineData("ambiguous", CardErrorKind.CardChanged)]
    [InlineData("different slot manufacturer", CardErrorKind.UnsupportedToken)]
    [InlineData("software slot", CardErrorKind.CardChanged)]
    [InlineData("different vendor", CardErrorKind.UnsupportedToken)]
    [InlineData("different model", CardErrorKind.UnsupportedToken)]
    [InlineData("serial changed", CardErrorKind.CardChanged)]
    [InlineData("different certificate", CardErrorKind.CardChanged)]
    [InlineData("public session required", CardErrorKind.CardChanged)]
    [InlineData("protected login", CardErrorKind.UnsupportedToken)]
    [InlineData("last try", CardErrorKind.UnsupportedToken)]
    [InlineData("last try before login", CardErrorKind.UnsupportedToken)]
    [InlineData("locked", CardErrorKind.PinBlocked)]
    [InlineData("pin exceeds token limit", CardErrorKind.InvalidPinFormat)]
    public void CryptoMate_refuses_unsafe_slot_token_or_pin_before_login(string scenario, CardErrorKind kind)
    {
        using var module = new Module { Family = TokenFamily.CryptoMate64, Scenario = scenario };
        var reader = scenario == "wrong reader" ? "ACS CryptoMate64 1" : module.ReaderName;
        byte[] certificate = scenario == "different certificate" ? [7] : [2];
        var pin = scenario == "pin exceeds token limit" ? module.ExpectedPin + "!" : module.ExpectedPin;
        var error = Assert.Throws<CardException>(() => module.Provider.Sign(Info, certificate, pin, reader, TestSerial));
        Assert.Equal(kind, error.Kind);
        Assert.DoesNotContain(pin, error.Message);
        Assert.DoesNotContain("SafeNet", error.Message);
        Assert.Equal(0, module.Logins + module.Logouts + module.Signs);
        Assert.Equal(module.Opens, module.Closes);
        Assert.Equal(1, module.Finalizes);
    }

    [Theory]
    [InlineData(256)]
    [InlineData(384)]
    [InlineData(512)]
    public void Full_width_reader_and_binary_fields_survive_discovery_and_signing(int signatureSize)
    {
        using var module = new Module { FullFields = true, SignatureSize = signatureSize };
        var provider = module.Provider;
        Assert.Equal(64, Encoding.UTF8.GetByteCount(module.ReaderName));
        using var discovery = provider.Certificates(module.ReaderName);
        var certificates = discovery.Certificates;
        Assert.Equal(2, certificates.Count);
        Assert.Equal(8192, certificates[1].Length);
        Assert.Equal(module.Certificate(1), certificates[0]);
        Assert.Equal(module.Certificate(2), certificates[1]);
        var signature = provider.Sign(Info, certificates[1], module.ExpectedPin, module.ReaderName, discovery.Serial);
        Assert.Equal(module.Signature, signature);
        Assert.Equal(module.Certificate(2), certificates[1]);
        Assert.Equal(1, module.Logins);
        Assert.Equal(1, module.Signs);
        Assert.Equal(1, module.Logouts);
        Assert.Equal(2, module.Closes);
        Assert.Equal(2, module.Finalizes);
    }

    [Theory]
    [InlineData("invalid length")]
    [InlineData("oversized id")]
    [InlineData("oversized certificate")]
    [InlineData("too many objects")]
    [InlineData("search failed")]
    [InlineData("search cleanup failed")]
    public void Failed_public_read_ends_search_and_releases_session_without_login(string scenario)
    {
        using var module = new Module { Scenario = scenario };
        Assert.Throws<CardException>(() => module.Provider.Certificates(Reader));
        Assert.Equal(1, module.EndSearches);
        Assert.Equal(1, module.Closes);
        Assert.Equal(1, module.Finalizes);
        Assert.Equal(0, module.Logins + module.Signs);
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
    [InlineData("shared module")]
    public void Refuse_before_login(string scenario)
    {
        using var module = new Module { Scenario = scenario };
        var reader = scenario == "wrong reader" ? "SafeNet Token JC" : Reader;
        byte[] cert = scenario == "different certificate" ? [7] : [2];
        var pin = scenario == "bad pin" ? "a\u0000bcdef" : TestPin;
        var digest = scenario == "bad digest" ? new byte[32] : Info;
        var error = Assert.Throws<CardException>(() => module.Provider.Sign(digest, cert, pin, reader, TestSerial));
        Assert.DoesNotContain(TestPin, error.Message);
        Assert.Equal(0, module.Logins + module.Logouts + module.Signs);
        Assert.Equal(module.Opens, module.Closes);
        Assert.Equal(module.Initializes, module.Finalizes);
    }

    [Theory]
    [InlineData(TokenFamily.SafeNetJava, 0xA0, CardErrorKind.WrongPin)]
    [InlineData(TokenFamily.SafeNetJava, 0xA4, CardErrorKind.PinBlocked)]
    [InlineData(TokenFamily.SafeNetJava, 0x100, CardErrorKind.UnsupportedToken)] // CKR_USER_ALREADY_LOGGED_IN
    [InlineData(TokenFamily.SafeNetJava, 0x30, CardErrorKind.CardNotResponding)]
    [InlineData(TokenFamily.CryptoMate64, 0xA0, CardErrorKind.WrongPin)]
    [InlineData(TokenFamily.CryptoMate64, 0xA4, CardErrorKind.PinBlocked)]
    [InlineData(TokenFamily.CryptoMate64, 0x100, CardErrorKind.UnsupportedToken)]
    [InlineData(TokenFamily.CryptoMate64, 0x30, CardErrorKind.CardNotResponding)]
    public void Failed_login_never_retries_signs_or_logs_out_another_session(TokenFamily family, int result, CardErrorKind kind)
    {
        using var module = new Module { Family = family, LoginResult = (uint)result };
        var error = Assert.Throws<CardException>(() => module.Provider.Sign(Info, [2], module.ExpectedPin, module.ReaderName, TestSerial));
        Assert.Equal(kind, error.Kind);
        Assert.DoesNotContain(module.ExpectedPin, error.Message);
        if (kind == CardErrorKind.CardNotResponding)
            Assert.StartsWith(family == TokenFamily.CryptoMate64 ? "CryptoMate PIN outcome unknown" : "SafeNet PIN outcome unknown", error.Message);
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
    [InlineData("bad key length", 0)]
    [InlineData("sign init failed", 0)]
    [InlineData("sign failed", 1)]
    [InlineData("logout failed", 1)]
    [InlineData("close failed", 1)]
    [InlineData("finalize failed", 1)]
    public void Every_failure_after_login_attempts_logout_and_closes_once(string scenario, int signs)
    {
        using var module = new Module { Scenario = scenario };
        Assert.Throws<CardException>(() => module.Provider.Sign(Info, [2], TestPin, Reader, TestSerial));
        Assert.Equal(1, module.Logins);
        Assert.Equal(signs, module.Signs);
        Assert.Equal(1, module.Logouts);
        Assert.Equal(1, module.Closes);
        Assert.Equal(1, module.Finalizes);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(257)]
    [InlineData(513)]
    [InlineData(-1)] // CK_UNAVAILABLE_INFORMATION
    public void Invalid_signature_size_is_rejected_after_one_call_with_full_cleanup(int returned)
    {
        using var module = new Module { ReturnedSize = unchecked((uint)returned) };
        Assert.Throws<CardException>(() => module.Provider.Sign(Info, [2], TestPin, Reader, TestSerial));
        Assert.Equal(1, module.Signs);
        Assert.Equal(1, module.Logouts);
        Assert.Equal(1, module.Closes);
        Assert.Equal(1, module.Finalizes);
    }

    private sealed class Module : IDisposable
    {
        internal bool Mpass { get; init; }
        internal TokenFamily Family { get; init; } = TokenFamily.SafeNetJava;
        internal string TokenSerial { get; set; } = "test 1";
        private bool IsCryptoMate => Family == TokenFamily.CryptoMate64;
        internal string Scenario { get; init; } = "";
        internal uint LoginResult { get; init; }
        internal bool FullFields { get; init; }
        internal string ReaderName => IsCryptoMate ? "ACS CryptoMate64 0" :
            FullFields ? new string('R', 62) + "ș" : Reader;
        internal string ExpectedPin => Mpass ? "0000" : IsCryptoMate ? "TestOnly" : FullFields ? TestPin.PadRight(64, '!') : TestPin;
        internal int SignatureSize { get; init; } = 256;
        internal uint? ReturnedSize { get; init; }
        internal byte[] Signature => Pattern(SignatureSize, 0xA5);
        internal int Initializes, Finalizes, Opens, Closes, Logins, Logouts, Signs, EndSearches;
        internal SafeNetClientProvider Provider => new(_table, Family);
        internal SafeNetClientProvider MpassProvider => SafeNetClientProvider.ForMpassTest(_table);
        private static readonly int s_tableSize = 2 + 44 * IntPtr.Size;
        private readonly nint _table = Marshal.AllocHGlobal(s_tableSize);
        private readonly List<Delegate> _callbacks = [];
        private readonly Queue<int> _matches = [];
        private bool _loggedIn;
        private int _tokenQueries;
        internal int TokenQueries => _tokenQueries;
        internal int? LowAtQuery { get; set; }

        // Binary values have embedded NULs and differ at the last byte, even at maximum width.
        private static byte[] Pattern(int length, byte last)
        {
            var bytes = new byte[length];
            for (var i = 0; i < bytes.Length - 1; i++) bytes[i] = (byte)(i % 256);
            bytes[^1] = last;
            return bytes;
        }

        internal byte[] Certificate(byte id) => Pattern(FullFields ? 8192 : 1, id);
        private byte[] KeyId(byte id) => Pattern(FullFields ? 256 : 2, id);

        private static bool Matches(nint data, uint length, byte[] expected)
        {
            if (data == 0 || length != expected.Length) return false;
            var actual = new byte[expected.Length];
            Marshal.Copy(data, actual, 0, actual.Length);
            return actual.AsSpan().SequenceEqual(expected);
        }

        private static bool HasAttribute(nint template, uint count, int type, byte[] expected)
        {
            for (var index = 0; index < count; index++)
            {
                var attr = template + index * (8 + IntPtr.Size);
                if (Marshal.ReadInt32(attr) != type) continue;
                var length = Marshal.ReadInt32(attr, 4 + IntPtr.Size);
                return Matches(Marshal.ReadIntPtr(attr, 4), unchecked((uint)length), expected);
            }
            return false;
        }

        private void Register<T>(int index, T function) where T : Delegate
        {
            _callbacks.Add(function);
            Marshal.WriteIntPtr(_table, 2 + index * IntPtr.Size, Marshal.GetFunctionPointerForDelegate(function));
        }

        internal Module(byte major = 2, bool hasSign = true)
        {
            Marshal.Copy(new byte[s_tableSize], 0, _table, s_tableSize);
            Marshal.WriteByte(_table, major);
            Marshal.WriteByte(_table, 1, 40);
            Register<Global>(0, _ => { if (Scenario == "shared module") return 0x191; Initializes++; return 0; });
            Register<Global>(1, _ => { Finalizes++; return Scenario == "finalize failed" ? 5u : 0u; });
            Register<SlotList>(4, (byte present, nint slots, ref uint count) =>
            {
                if (present != 1 || (slots != 0 && count < 2)) return 5;
                count = Scenario == "slot count changed" && slots == 0 ? 3u : 2u;
                if (slots != 0) Marshal.Copy(new[] { 41, 42 }, 0, slots, 2);
                return 0;
            });
            Register<Query>(5, (slot, data) =>
            {
                var name = slot == 42 || Scenario == "ambiguous" ? ReaderName : Reader + "1";
                var description = new byte[64];
                Array.Fill(description, (byte)' ');
                Encoding.UTF8.GetBytes(name, description);
                Marshal.Copy(description, 0, data, 64);
                var vendor = IsCryptoMate && Scenario != "different slot manufacturer" ? "ACS" : "Other";
                Marshal.Copy(Encoding.ASCII.GetBytes(vendor.PadRight(32)), 0, data + 64, 32);
                Marshal.WriteInt32(data, 96, Scenario == "software slot" ? 1 : 5);
                return 0;
            });
            Register<Query>(6, (_, data) =>
            {
                var acs = Scenario == "foreign token" ? !IsCryptoMate : IsCryptoMate;
                var manufacturer = acs ? "Advanced Card Systems Ltd." : "SafeNet, Inc.";
                var model = acs ? "ACOS5-64" : "eToken 5110";
                if (Mpass) { manufacturer = "Gemalto"; model = "ID Prime MD"; }
                if (Scenario == "different vendor") manufacturer = "Other";
                if (Scenario == "different model") model = "Other";
                var serial = Scenario == "serial changed" && _tokenQueries != 0 ? "test 2" : TokenSerial;
                if (FullFields) serial = "test-serial-full";
                _tokenQueries++;
                Marshal.Copy(Encoding.ASCII.GetBytes(manufacturer.PadRight(32)), 0, data + 32, 32);
                Marshal.Copy(Encoding.ASCII.GetBytes(model.PadRight(16)), 0, data + 64, 16);
                if (Scenario == "missing serial") serial = "";
                Marshal.Copy(Encoding.ASCII.GetBytes(serial.PadRight(16)), 0, data + 80, 16);
                var flags = Scenario switch
                {
                    "locked" => 0x40000,
                    "last try" => 0x20000,
                    "last try before login" when _tokenQueries > 1 => 0x20000,
                    "protected login" => 0x100,
                    _ => 0,
                };
                if (LowAtQuery is { } low && _tokenQueries >= low) flags |= 0x10000;
                Marshal.WriteInt32(data, 96, 0x40C | flags);
                Marshal.WriteInt32(data, 116, IsCryptoMate ? 8 : 64);
                Marshal.WriteInt32(data, 120, 4);
                return 0;
            });
            Register<Mechanism>(8, (slot, type, data) =>
            {
                if (slot != 42 || type != 1) return 5;
                Marshal.WriteInt32(data, 8, Scenario == "no signing mechanism" ? 0 : 0x800);
                return 0;
            });
            Register<Open>(12, (uint slot, uint flags, nint app, nint notify, out uint handle) =>
            {
                handle = 0;
                if (slot != 42 || flags != 4 || app != 0 || notify != 0) return 5;
                Opens++;
                handle = 123;
                return 0;
            });
            Register<Simple>(13, _ => { Closes++; return Scenario == "close failed" ? 5u : 0u; });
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
                if (role != 1 || !Matches(data, length, Encoding.ASCII.GetBytes(ExpectedPin))) return 5;
                _loggedIn = LoginResult == 0;
                return LoginResult;
            });
            Register<Simple>(19, _ => { Logouts++; _loggedIn = false; return Scenario == "logout failed" ? 5u : 0u; });
            Register<Read>(24, (_, obj, attr, count) =>
            {
                if (count != 1 || attr == 0) return 5;
                var type = Marshal.ReadInt32(attr);
                byte[] value = type switch
                {
                    0x11 => Certificate(Scenario == "duplicate certificate" ? (byte)2 : (byte)obj),
                    0x102 => KeyId(Scenario == "duplicate id" ? (byte)2 : (byte)obj),
                    0x100 => BitConverter.GetBytes(Scenario == "wrong type" ? 3 : 0),
                    2 => [1],
                    0x108 => [Scenario == "cannot sign" ? (byte)0 : (byte)1],
                    _ => [],
                };
                var data = Marshal.ReadIntPtr(attr, 4);
                if (data == 0 || value.Length > Marshal.ReadInt32(attr, 4 + IntPtr.Size)) return 5;
                Marshal.Copy(value, 0, data, value.Length);
                // Misreport sizes without ever writing beyond the caller's buffer.
                var returned = Scenario switch
                {
                    "invalid length" => -1,
                    "oversized id" when type == 0x102 => 257,
                    "oversized certificate" when type == 0x11 => 8193,
                    "bad key length" when type == 0x100 => 3,
                    _ => value.Length,
                };
                Marshal.WriteInt32(attr, 4 + IntPtr.Size, returned);
                return 0;
            });
            Register<Init>(26, (_, attrs, count) =>
            {
                if (attrs == 0 || count is not (3 or 4) || !HasAttribute(attrs, count, 1, [1])) return 5;
                if (!_loggedIn && count == 4)
                {
                    if (!HasAttribute(attrs, count, 0, BitConverter.GetBytes(1)) ||
                        !HasAttribute(attrs, count, 0x80, BitConverter.GetBytes(0)) ||
                        !HasAttribute(attrs, count, 2, [0])) return 5;
                    _matches.Enqueue(1);
                    _matches.Enqueue(2);
                }
                else if (_loggedIn && count == 3)
                {
                    if (!HasAttribute(attrs, count, 0, BitConverter.GetBytes(3)) ||
                        !HasAttribute(attrs, count, 0x102, KeyId(2))) return 5;
                    if (Scenario != "missing key") _matches.Enqueue(73);
                    if (Scenario == "duplicate key") _matches.Enqueue(74);
                }
                else return 5;
                return 0;
            });
            Register<Find>(27, (uint session, out uint obj, uint max, out uint count) =>
            {
                count = 0;
                obj = 0;
                if (session != 123 || max != 1 || Scenario == "search failed") return 5;
                if (_matches.TryDequeue(out var match))
                {
                    obj = (uint)match;
                    count = Scenario == "too many objects" ? 2u : 1u;
                }
                return 0;
            });
            Register<Simple>(28, _ => { EndSearches++; return Scenario == "search cleanup failed" ? 5u : 0u; });
            Register<Init>(42, (_, mechanism, key) =>
                _loggedIn && key == 73 && Scenario != "sign init failed" && mechanism != 0 && Marshal.ReadInt32(mechanism) == 1 &&
                Marshal.ReadIntPtr(mechanism, 4) == 0 && Marshal.ReadInt32(mechanism, 4 + IntPtr.Size) == 0 ? 0u : 5u);
            if (!hasSign) return;
            Register<Sign>(43, (uint session, nint data, uint length, nint output, ref uint size) =>
            {
                Signs++;
                if (session != 123 || output == 0 || size < SignatureSize || Scenario == "sign failed" ||
                    !Matches(data, length, Mpass ? MpassInfo : Info)) return 5;
                Marshal.Copy(Signature, 0, output, SignatureSize);
                size = ReturnedSize ?? (uint)SignatureSize;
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
