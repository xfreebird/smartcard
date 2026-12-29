using System.Globalization;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
#if LEGACY
using NativeLibrary = MoldSign.Core.WindowsLibraries;
#endif

namespace MoldSign.Core;

// A discovery result belongs to one in-memory selection. No reader-to-serial cache
// on the provider, which can be reused for unrelated requests.
internal sealed class ClientCertificates(IReadOnlyList<byte[]> certificates, ReadOnlySpan<byte> serial) : IDisposable
{
    internal IReadOnlyList<byte[]> Certificates { get; } = certificates;
    internal byte[] Serial { get; } = serial.ToArray();
    public void Dispose() => CryptographicOperations.ZeroMemory(Serial);
}

internal interface ISafeNetClientProvider
{
    ClientCertificates Certificates(string reader);
    byte[] Sign(byte[] digestInfo, byte[] certificate, string pin, string reader, byte[] expectedSerial);
}

/// <summary>
/// Opt-in Windows PKCS#11 access for the original Java eToken and ACS CryptoMate64.
/// The caller checks the ATR, issuer and key usage, and verifies the resulting signature.
/// </summary>
internal sealed partial class SafeNetClientProvider : ISafeNetClientProvider
{
    // Cryptoki's initialization and login state are shared across the process.
    private static readonly object s_gate = new();
    private readonly nint _testFunctions;
    private readonly bool _isCryptoMate;
    private string TokenName => _isCryptoMate ? "CryptoMate" : "SafeNet";

    // Bind one family to one system module. Never probe another client on failure.
    internal string ModuleName => _isCryptoMate ? "acospkcs11.dll" : "eTPKCS11.dll";

    internal SafeNetClientProvider(TokenFamily family = TokenFamily.SafeNetJava) =>
        _isCryptoMate = family switch
        {
            TokenFamily.SafeNetJava => false,
            TokenFamily.CryptoMate64 => true,
            _ => throw new ArgumentOutOfRangeException(nameof(family)),
        };

    // Tests implement the Cryptoki ABI in memory. No configurable module path.
    internal SafeNetClientProvider(nint testFunctions, TokenFamily family = TokenFamily.SafeNetJava) : this(family) =>
        _testFunctions = testFunctions != 0 ? testFunctions : throw new ArgumentException(nameof(testFunctions));

    public ClientCertificates Certificates(string reader) => WithSession(reader, session => session.Discover());

    public byte[] Sign(byte[] digestInfo, byte[] certificate, string pin, string reader, byte[] expectedSerial)
    {
        if (_mpass) throw Unsupported(); // The MPass capability has a separate constrained entry point.
        var validPin = _isCryptoMate ? TokenRecognizer.IsValidCryptoMatePin(pin) : TokenRecognizer.IsValidSafeNetClientPin(pin);
        if (!validPin) throw InvalidPin();
        var info = (byte[])digestInfo.Clone();
        TokenRecognizer.ValidateSigningDigestInfo(info, sha256Only: true);
        if (certificate is not { Length: > 0 and <= MaxCertificate } || expectedSerial is not { Length: 16 })
            throw Changed();
        var expected = (byte[])certificate.Clone();
        var serial = (byte[])expectedSerial.Clone();
        try
        {
            return WithSession(reader, session =>
            {
                if (!session.MatchesSerial(serial)) throw Changed();
                // Re-enumerate on this session before exposing the PIN. Never use stale object handles.
                var selected = session.PublicCertificates().SingleOrDefault(c => c.Der.AsSpan().SequenceEqual(expected));
                if (selected is null) throw Changed();
                return session.SignOnce(selected.Id, pin, info);
            });
        }
        finally { CryptographicOperations.ZeroMemory(serial); }
    }

    private const int MaxCertificate = 8192;
    private const uint Ok = 0, SerialSession = 4, PublicSession = 0, UserSession = 1, User = 1;
    private const uint AttributeTypeInvalid = 0x12, PinIncorrect = 0xA0, PinExpired = 0xA3, PinLocked = 0xA4;
    private const uint AlreadyLoggedIn = 0x100;
    private const uint Class = 0, Token = 1, Private = 2, Value = 0x11, CertificateType = 0x80;
    private const uint KeyType = 0x100, Id = 0x102, CanSign = 0x108;
    private const uint CertificateObject = 1, X509 = 0, PrivateKey = 3, Rsa = 0, RsaPkcs = 1;

    private CardException Unsupported() =>
        new(CardErrorKind.UnsupportedToken, _isCryptoMate
            ? "A compatible Windows ACS PKCS#11 client is required."
            : "A compatible Windows SafeNet Authentication Client is required.");
    private static CardException Changed() =>
        new(CardErrorKind.CardChanged, "Token reader, certificate or signing key changed.");
    private CardException InvalidPin() =>
        new(CardErrorKind.InvalidPinFormat, $"Invalid {TokenName} PIN format.");
    private CardException Blocked() =>
        new(CardErrorKind.PinBlocked, $"{TokenName} PIN blocked.", remainingAttempts: 0);
    private static void Check(uint result)
    {
        if (result != Ok) throw new CardException(CardErrorKind.CardNotResponding, "PKCS#11 client operation failed.");
    }

#if !LEGACY
    [LibraryImport("kernel32.dll", EntryPoint = "LoadLibraryExW", StringMarshalling = StringMarshalling.Utf16)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial nint LoadLibraryEx(string path, nint reserved, uint flags);
#endif

    // Windows constructs the PC/SC name from vendor, device type and unit. A removable
    // ACOS5-64 smart card in another ACS reader can present the same token metadata.
    private static bool IsCryptoMateReader(string reader)
    {
        const string prefix = "ACS CryptoMate64 ";
        return reader.StartsWith(prefix, StringComparison.Ordinal) &&
            uint.TryParse(reader.Substring(prefix.Length), NumberStyles.None, CultureInfo.InvariantCulture, out _);
    }

    private T WithSession<T>(string reader, Func<Session, T> operation)
    {
        if (string.IsNullOrWhiteSpace(reader) || reader.IndexOf('\0') >= 0 || Encoding.UTF8.GetByteCount(reader) > 64)
            throw Changed();
        if (_isCryptoMate && !IsCryptoMateReader(reader)) throw Unsupported();
        lock (s_gate)
        {
            if (_testFunctions != 0) return Run(_testFunctions, reader, operation);
            using var approved = _mpass ? MpassSacApprovedModule.TryOpen() ?? throw Unsupported() : null;
#if LEGACY
            var module = WindowsLibraries.LoadClient(ModuleName);
#else
            if (!OperatingSystem.IsWindows()) throw Unsupported();
            // Use the OS system directory even if PATH, SystemRoot or the working directory is untrusted.
            const uint LoadLibrarySearchSystem32 = 0x800;
            var directory = Environment.SystemDirectory;
            if (!Path.IsPathFullyQualified(directory)) throw Unsupported();
            var module = LoadLibraryEx(Path.Combine(directory, ModuleName), 0, LoadLibrarySearchSystem32);
#endif
            if (module == 0) throw Unsupported();
            try
            {
                if (!NativeLibrary.TryGetExport(module, "C_GetFunctionList", out var address)) throw Unsupported();
                var getFunctions = Marshal.GetDelegateForFunctionPointer<GetFunctionList>(address);
                if (getFunctions(out var functions) != Ok) throw Unsupported();
                return Run(functions, reader, operation);
            }
            finally { NativeLibrary.Free(module); }
        }
    }

    private T Run<T>(nint table, string reader, Func<Session, T> operation)
    {
        // A pre-initialized client can have sessions belonging to another consumer. Never finalize those.
        if (table == 0 || Marshal.ReadByte(table) is not (2 or 3)) throw Unsupported();
        var api = new Functions(table);
        if (api.Initialize(0) != Ok) throw Unsupported();
        uint close = Ok, finalize;
        T result;
        try
        {
            var slot = ReaderSlot(api, reader);
            var token = ReadToken(api, slot);
            Check(api.OpenSession(slot, SerialSession, 0, 0, out var handle));
            if (handle == 0) throw Changed();
            try
            {
                var session = new Session(this, api, slot, handle, reader, token);
                session.RequireState(PublicSession);
                result = operation(session);
            }
            finally { close = api.CloseSession(handle); }
        }
        finally { finalize = api.FinalizeModule(0); }
        if ((close != Ok || finalize != Ok) && result is ClientCertificates discovery) discovery.Dispose();
        Check(close);
        Check(finalize);
        return result;
    }

    private static ReadOnlySpan<byte> Field(ReadOnlySpan<byte> data)
    {
        var length = data.Length;
        while (length > 0 && data[length - 1] is 0 or 32) length--;
        return data.Slice(0, length);
    }

    private uint ReaderSlot(Functions api, string reader)
    {
        const uint TokenPresent = 1, HardwareSlot = 4;
        var expected = Encoding.UTF8.GetBytes(reader);
        uint count = 0;
        Check(api.GetSlotList(1, 0, ref count));
        if (count is 0 or > 64) throw Changed();
        var capacity = count;
        using var slots = new Pinned<uint>(new uint[capacity]);
        Check(api.GetSlotList(1, slots.Address, ref count));
        if (count != capacity) throw Changed();
        uint? found = null;
        for (var i = 0; i < count; i++)
        {
            using var info = new Pinned<SlotInfo>([default]);
            Check(api.GetSlotInfo(slots.Items[i], info.Address));
            ref var slot = ref info.Items[0];
            // CK_SLOT_INFO is space-padded UTF-8. No substring, token label, or sole-slot fallback.
            var description = Field(slot.Description);
            if (!description.SequenceEqual(expected)) continue;
            if (found.HasValue || (slot.Flags & (TokenPresent | HardwareSlot)) != (TokenPresent | HardwareSlot))
                throw Changed();
            if (_isCryptoMate && !Field(slot.Manufacturer).SequenceEqual("ACS"u8)) throw Unsupported();
            found = slots.Items[i];
        }
        return found ?? throw Changed();
    }

    private bool MatchesToken(ReadOnlySpan<byte> manufacturer, ReadOnlySpan<byte> model)
    {
        if (_mpass) return manufacturer.SequenceEqual("Gemalto"u8) && model.SequenceEqual("ID Prime MD"u8);
        if (_isCryptoMate)
            return manufacturer.SequenceEqual("Advanced Card Systems Ltd."u8) && model.SequenceEqual("ACOS5-64"u8);
        return (manufacturer.SequenceEqual("SafeNet, Inc."u8) || manufacturer.SequenceEqual("SafeNet"u8) ||
                manufacturer.SequenceEqual("Thales"u8) || manufacturer.SequenceEqual("Gemalto"u8) ||
                manufacturer.SequenceEqual("Aladdin Knowledge Systems Ltd."u8)) &&
               (model.SequenceEqual("eToken"u8) || model.SequenceEqual("eToken 5110"u8) ||
                model.SequenceEqual("eToken 5110 SC"u8));
    }

    private TokenInfo ReadToken(Functions api, uint slot)
    {
        const uint LoginRequired = 4, PinInitialized = 8, ProtectedPath = 0x100, TokenInitialized = 0x400;
        const uint FinalTry = 0x20000, Locked = 0x40000, ChangeRequired = 0x80000, ErrorState = 0x1000000;
        const uint Required = LoginRequired | PinInitialized | TokenInitialized, SignFlag = 0x800;
        using var info = new Pinned<TokenInfo>([default]);
        Check(api.GetTokenInfo(slot, info.Address));
        ref var token = ref info.Items[0];
        if (!MatchesToken(Field(token.Manufacturer), Field(token.Model)) || Field(token.Serial).IsEmpty)
            throw Unsupported();
        if ((token.Flags & Locked) != 0) throw Blocked();
        // This is SAC's credential state, not a claim about the native card's PIN value or counter.
        if (_mpass && (token.Flags & 0x10000) != 0)
            throw new CardException(CardErrorKind.TokenPinAttemptsLow, MpassSacOperation.LowAttempts);
        if ((token.Flags & FinalTry) != 0)
            throw new CardException(CardErrorKind.UnsupportedToken, $"{TokenName} has one PIN attempt left. Check the token before continuing.");
        if ((token.Flags & Required) != Required || (token.Flags & (ProtectedPath | ChangeRequired | ErrorState)) != 0)
            throw Unsupported();
        using var mechanism = new Pinned<MechanismInfo>([default]);
        if (api.GetMechanismInfo(slot, RsaPkcs, mechanism.Address) != Ok || (mechanism.Items[0].Flags & SignFlag) == 0)
            throw Unsupported();
        return token;
    }

    private sealed record PublicCertificate(byte[] Der, byte[] Id);

    private readonly struct Session(SafeNetClientProvider provider, Functions api, uint slot, uint handle,
        string reader, TokenInfo original)
    {
        internal bool MatchesSerial(ReadOnlySpan<byte> serial)
        {
            var previous = original;
            return serial.SequenceEqual(previous.Serial);
        }

        internal void RequireState(uint state)
        {
            using var info = new Pinned<SessionInfo>([default]);
            Check(api.GetSessionInfo(handle, info.Address));
            var session = info.Items[0];
            if (session.Slot != slot || session.State != state || session.Flags != SerialSession)
                throw Changed();
        }

        internal ClientCertificates Discover()
        {
            var certificates = PublicCertificates().Select(entry => entry.Der).ToArray();
            var token = RecheckPublicToken();
            return new ClientCertificates(certificates, token.Serial);
        }

        internal List<PublicCertificate> PublicCertificates()
        {
            using var kind = new Pinned<uint>([CertificateObject]);
            using var type = new Pinned<uint>([X509]);
            using var yes = new Pinned<byte>([1]);
            using var no = new Pinned<byte>([0]);
            var certificates = new List<PublicCertificate>();
            foreach (var cert in Find([
                new(Class, kind.Address, 4), new(CertificateType, type.Address, 4),
                new(Token, yes.Address, 1), new(Private, no.Address, 1),
            ]))
            {
                var id = Read(cert, Id, 256);
                if (id.Length == 0) continue; // No link to a private key, e.g. a CA.
                var der = Read(cert, Value, MaxCertificate);
                if (der.Length == 0 || certificates.Any(item => item.Id.AsSpan().SequenceEqual(id) ||
                    item.Der.AsSpan().SequenceEqual(der))) throw Changed();
                certificates.Add(new(der, id));
            }
            return certificates;
        }

        private List<uint> Find(Attribute[] attributes)
        {
            using var template = new Pinned<Attribute>(attributes);
            Check(api.FindObjectsInit(handle, template.Address, (uint)attributes.Length));
            var objects = new List<uint>();
            uint end;
            try
            {
                while (true)
                {
                    Check(api.FindObjects(handle, out var obj, 1, out var count));
                    if (count == 0) break;
                    if (count != 1 || obj == 0 || objects.Count >= 64 || objects.Contains(obj)) throw Changed();
                    objects.Add(obj);
                }
            }
            finally { end = api.FindObjectsFinal(handle); }
            Check(end);
            return objects;
        }

        private byte[] Read(uint obj, uint type, int capacity)
        {
            using var buffer = new Pinned<byte>(new byte[capacity]);
            using var attribute = new Pinned<Attribute>([new(type, buffer.Address, (uint)capacity)]);
            var status = api.GetAttributeValue(handle, obj, attribute.Address, 1);
            if (type == Id && status == AttributeTypeInvalid) return [];
            Check(status);
            var length = attribute.Items[0].Length;
            if (length > capacity) throw Changed();
            return buffer.Items.AsSpan(0, (int)length).ToArray();
        }

        private uint SigningKey(byte[] id)
        {
            using var kind = new Pinned<uint>([PrivateKey]);
            using var yes = new Pinned<byte>([1]);
            using var bytes = new Pinned<byte>(id);
            var keys = Find([
                new(Class, kind.Address, 4), new(Token, yes.Address, 1), new(Id, bytes.Address, (uint)id.Length),
            ]);
            if (keys.Count != 1) throw Changed();
            var key = keys[0];
            var type = Read(key, KeyType, 4);
            if (type.Length != 4 || BitConverter.ToUInt32(type, 0) != Rsa ||
                Read(key, Private, 1) is not [1] || Read(key, CanSign, 1) is not [1]) throw Changed();
            return key;
        }

        private TokenInfo RecheckPublicToken()
        {
            if (provider.ReaderSlot(api, reader) != slot) throw Changed();
            var token = provider.ReadToken(api, slot);
            if (!MatchesSerial(token.Serial)) throw Changed();
            RequireState(PublicSession);
            return token;
        }

        private void Login(string pin, Action? beforePin = null)
        {
            var token = RecheckPublicToken();
            if (pin.Length < token.MinPin || pin.Length > token.MaxPin) throw provider.InvalidPin();
            using var encoded = new Pinned<byte>(new byte[pin.Length]);
            uint result;
            try
            {
                Encoding.ASCII.GetBytes(pin, 0, pin.Length, encoded.Items, 0);
                beforePin?.Invoke();
                result = api.Login(handle, User, encoded.Address, (uint)encoded.Items.Length);
            }
            finally { CryptographicOperations.ZeroMemory(encoded.Items); }
            if (result is >= PinIncorrect and <= PinExpired)
                throw new CardException(CardErrorKind.WrongPin, $"{provider.TokenName} PIN rejected.");
            if (result == PinLocked) throw provider.Blocked();
            if (result == AlreadyLoggedIn) throw provider.Unsupported();
            if (result != Ok) throw new CardException(CardErrorKind.CardNotResponding,
                $"{provider.TokenName} PIN outcome unknown. Stop and check the token before another attempt.");
        }

        internal byte[] SignOnce(byte[] id, string pin, byte[] digestInfo, Action? beforePin = null)
        {
            var signature = new byte[512]; // RSA-2048/3072/4096, one C_Sign call with no length probe.
            uint length = (uint)signature.Length, logout;
            Login(pin, beforePin);
            try
            {
                RequireState(UserSession);
                var key = SigningKey(id);
                using var mechanism = new Pinned<Mechanism>([new() { Type = RsaPkcs }]);
                Check(api.SignInit(handle, mechanism.Address, key));
                using var input = new Pinned<byte>(digestInfo);
                using var output = new Pinned<byte>(signature);
                Check(api.Sign(handle, input.Address, (uint)digestInfo.Length, output.Address, ref length));
                if (length is not (256 or 384 or 512)) throw Changed();
            }
            finally { logout = api.Logout(handle); }
            Check(logout);
            return signature.AsSpan(0, (int)length).ToArray();
        }
    }

    // Native operations are synchronous. Keep each backing array rooted and at a stable address
    // until the call (including any nested CK_ATTRIBUTE values) has returned or thrown.
    private sealed class Pinned<T>(T[] items) : IDisposable where T : unmanaged
    {
        private GCHandle _handle = GCHandle.Alloc(items, GCHandleType.Pinned);
        public T[] Items { get; } = items;
        public nint Address => _handle.AddrOfPinnedObject();
        public void Dispose()
        {
            if (_handle.IsAllocated) _handle.Free();
        }
    }

#if !LEGACY
    [InlineArray(16)] private struct Bytes16 { private byte _element; }
    [InlineArray(32)] private struct Bytes32 { private byte _element; }
    [InlineArray(64)] private struct Bytes64 { private byte _element; }
#endif

    // OASIS Cryptoki 2.40 §§2–3, CK_FUNCTION_LIST through C_Sign. On Windows CK_ULONG is
    // always 32 bits and structures use one-byte packing, including the function table.
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct Attribute(uint type, nint data, uint length)
    {
        public uint Type = type;
        public nint Data = data;
        public uint Length = length;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct Mechanism { public uint Type; public nint Parameter; public uint Length; }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct MechanismInfo { public uint MinBits, MaxBits, Flags; }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct SlotInfo
    {
        public Bytes64 Description;
        public Bytes32 Manufacturer;
        public uint Flags;
        public ushort HardwareVersion, FirmwareVersion;
    }

    [StructLayout(LayoutKind.Explicit, Size = 160)]
    private struct TokenInfo
    {
        [FieldOffset(32)] public Bytes32 Manufacturer;
        [FieldOffset(64)] public Bytes16 Model;
        [FieldOffset(80)] public Bytes16 Serial;
        [FieldOffset(96)] public uint Flags;
        [FieldOffset(116)] public uint MaxPin;
        [FieldOffset(120)] public uint MinPin;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct SessionInfo { public uint Slot, State, Flags, DeviceError; }

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate uint GetFunctionList(out nint table);

    internal static class Cryptoki
    {
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Global(nint reserved);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint SlotList(byte present, nint slots, ref uint count);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Query(uint id, nint value);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Mechanism(uint slot, uint type, nint data);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Open(uint slot, uint flags, nint app, nint notify, out uint session);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Simple(uint session);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Login(uint session, uint user, nint pin, uint length);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Read(uint session, uint obj, nint attr, uint count);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Init(uint session, nint pointer, uint value);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Find(uint session, out uint obj, uint max, out uint count);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint Sign(uint session, nint data, uint length, nint signature, ref uint size);
    }

    // CK_VERSION is two bytes, followed immediately by the packed C function pointers.
    // Resolve the entire required subset before initializing the module or accepting a PIN.
    private sealed class Functions(nint table)
    {
        private static T Bind<T>(nint table, int index) where T : Delegate
        {
            var address = Marshal.ReadIntPtr(table, 2 + index * IntPtr.Size);
            if (address == IntPtr.Zero) throw new CardException(CardErrorKind.UnsupportedToken, "Incomplete PKCS#11 client.");
            return Marshal.GetDelegateForFunctionPointer<T>(address);
        }

        public readonly Cryptoki.Global Initialize = Bind<Cryptoki.Global>(table, 0);
        public readonly Cryptoki.Global FinalizeModule = Bind<Cryptoki.Global>(table, 1);
        public readonly Cryptoki.SlotList GetSlotList = Bind<Cryptoki.SlotList>(table, 4);
        public readonly Cryptoki.Query GetSlotInfo = Bind<Cryptoki.Query>(table, 5);
        public readonly Cryptoki.Query GetTokenInfo = Bind<Cryptoki.Query>(table, 6);
        public readonly Cryptoki.Mechanism GetMechanismInfo = Bind<Cryptoki.Mechanism>(table, 8);
        public readonly Cryptoki.Open OpenSession = Bind<Cryptoki.Open>(table, 12);
        public readonly Cryptoki.Simple CloseSession = Bind<Cryptoki.Simple>(table, 13);
        public readonly Cryptoki.Query GetSessionInfo = Bind<Cryptoki.Query>(table, 15);
        public readonly Cryptoki.Login Login = Bind<Cryptoki.Login>(table, 18);
        public readonly Cryptoki.Simple Logout = Bind<Cryptoki.Simple>(table, 19);
        public readonly Cryptoki.Read GetAttributeValue = Bind<Cryptoki.Read>(table, 24);
        public readonly Cryptoki.Init FindObjectsInit = Bind<Cryptoki.Init>(table, 26);
        public readonly Cryptoki.Find FindObjects = Bind<Cryptoki.Find>(table, 27);
        public readonly Cryptoki.Simple FindObjectsFinal = Bind<Cryptoki.Simple>(table, 28);
        public readonly Cryptoki.Init SignInit = Bind<Cryptoki.Init>(table, 42);
        public readonly Cryptoki.Sign Sign = Bind<Cryptoki.Sign>(table, 43);
    }
}
