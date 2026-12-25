using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Core;

internal interface ISafeNetClientProvider
{
    IReadOnlyList<byte[]> Certificates(string reader);
    byte[] Sign(byte[] digestInfo, byte[] certificate, string pin, string reader);
}

/// <summary>
/// Opt-in Windows SafeNet Authentication Client access for the original Java eToken.
/// The caller checks the ATR, issuer and key usage, and verifies the resulting signature.
/// </summary>
internal sealed unsafe partial class SafeNetClientProvider : ISafeNetClientProvider
{
    // Cryptoki's initialization and login state are shared across the process.
    private static readonly object s_gate = new();
    private readonly nint _testFunctions;

    internal SafeNetClientProvider() { }

    // Tests implement the Cryptoki ABI in memory. No configurable module path.
    internal SafeNetClientProvider(nint testFunctions) =>
        _testFunctions = testFunctions != 0 ? testFunctions : throw new ArgumentException(nameof(testFunctions));

    public IReadOnlyList<byte[]> Certificates(string reader) => WithSession(reader, session =>
        session.PublicCertificates().Select(entry => entry.Der).ToArray());

    public byte[] Sign(byte[] digestInfo, byte[] certificate, string pin, string reader)
    {
        if (!TokenRecognizer.IsValidSafeNetClientPin(pin)) throw InvalidPin();
        var info = (byte[])digestInfo.Clone();
        TokenRecognizer.ValidateSigningDigestInfo(info, sha256Only: true);
        if (certificate is not { Length: > 0 and <= MaxCertificate }) throw Changed();
        var expected = (byte[])certificate.Clone();
        return WithSession(reader, session =>
        {
            // Re-enumerate on this session before exposing the PIN. Never use stale object handles.
            var selected = session.PublicCertificates().SingleOrDefault(c => c.Der.AsSpan().SequenceEqual(expected));
            if (selected is null) throw Changed();
            return session.SignOnce(selected.Id, pin, info);
        });
    }

    private const int MaxCertificate = 8192;
    private const uint Ok = 0, SerialSession = 4, PublicSession = 0, UserSession = 1, User = 1;
    private const uint AttributeTypeInvalid = 0x12, PinIncorrect = 0xA0, PinExpired = 0xA3, PinLocked = 0xA4;
    private const uint AlreadyLoggedIn = 0x100;
    private const uint Class = 0, Token = 1, Private = 2, Value = 0x11, CertificateType = 0x80;
    private const uint KeyType = 0x100, Id = 0x102, CanSign = 0x108;
    private const uint CertificateObject = 1, X509 = 0, PrivateKey = 3, Rsa = 0, RsaPkcs = 1;

    private static CardException Unsupported() =>
        new(CardErrorKind.UnsupportedToken, "A compatible Windows SafeNet Authentication Client is required.");
    private static CardException Changed() =>
        new(CardErrorKind.CardChanged, "SafeNet reader, certificate or signing key changed.");
    private static CardException InvalidPin() =>
        new(CardErrorKind.InvalidPinFormat, "Invalid SafeNet PIN format.");
    private static CardException Blocked() =>
        new(CardErrorKind.PinBlocked, "SafeNet PIN blocked.", remainingAttempts: 0);
    private static void Check(uint result)
    {
        if (result != Ok) throw new CardException(CardErrorKind.CardNotResponding, "SafeNet client operation failed.");
    }

    [LibraryImport("kernel32.dll", EntryPoint = "LoadLibraryExW", StringMarshalling = StringMarshalling.Utf16)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial nint LoadLibraryEx(string path, nint reserved, uint flags);

    private T WithSession<T>(string reader, Func<Session, T> operation)
    {
        if (string.IsNullOrWhiteSpace(reader) || reader.Contains('\0') || Encoding.UTF8.GetByteCount(reader) > 64)
            throw Changed();
        lock (s_gate)
        {
            if (_testFunctions != 0) return Run((Functions*)_testFunctions, reader, operation);
            if (!OperatingSystem.IsWindows()) throw Unsupported();
            // Use the OS system directory even if PATH, SystemRoot or the working directory is untrusted.
            const uint LoadLibrarySearchSystem32 = 0x800;
            var directory = Environment.SystemDirectory;
            if (!Path.IsPathFullyQualified(directory)) throw Unsupported();
            var module = LoadLibraryEx(Path.Combine(directory, "eTPKCS11.dll"), 0, LoadLibrarySearchSystem32);
            if (module == 0) throw Unsupported();
            try
            {
                if (!NativeLibrary.TryGetExport(module, "C_GetFunctionList", out var address)) throw Unsupported();
                var getFunctions = (delegate* unmanaged[Cdecl]<Functions**, uint>)address;
                Functions* functions = null;
                if (getFunctions(&functions) != Ok) throw Unsupported();
                return Run(functions, reader, operation);
            }
            finally { NativeLibrary.Free(module); }
        }
    }

    private static T Run<T>(Functions* api, string reader, Func<Session, T> operation)
    {
        // A pre-initialized client can have sessions belonging to another consumer. Never finalize those.
        if (api == null || !api->Complete || api->Initialize(null) != Ok) throw Unsupported();
        uint close = Ok, finalize;
        T result;
        try
        {
            var slot = ReaderSlot(api, reader);
            var token = ReadToken(api, slot);
            uint handle = 0;
            Check(api->OpenSession(slot, SerialSession, null, null, &handle));
            if (handle == 0) throw Changed();
            try
            {
                var session = new Session(api, slot, handle, reader, token);
                session.RequireState(PublicSession);
                result = operation(session);
            }
            finally { close = api->CloseSession(handle); }
        }
        finally { finalize = api->FinalizeModule(null); }
        Check(close);
        Check(finalize);
        return result;
    }

    private static ReadOnlySpan<byte> Field(byte* data, int length) =>
        new ReadOnlySpan<byte>(data, length).TrimEnd(" \0"u8);

    private static uint ReaderSlot(Functions* api, string reader)
    {
        const uint TokenPresent = 1, HardwareSlot = 4;
        var expected = Encoding.UTF8.GetBytes(reader);
        uint count = 0;
        Check(api->GetSlotList(1, null, &count));
        if (count is 0 or > 64) throw Changed();
        var capacity = count;
        uint* slots = stackalloc uint[(int)capacity];
        Check(api->GetSlotList(1, slots, &count));
        if (count != capacity) throw Changed();
        uint? found = null;
        for (var i = 0; i < count; i++)
        {
            SlotInfo slot = default;
            Check(api->GetSlotInfo(slots[i], &slot));
            // CK_SLOT_INFO is space-padded UTF-8. No substring, token label, or sole-slot fallback.
            var description = Field(slot.Description, 64);
            if (!description.SequenceEqual(expected)) continue;
            if (found.HasValue || (slot.Flags & (TokenPresent | HardwareSlot)) != (TokenPresent | HardwareSlot))
                throw Changed();
            found = slots[i];
        }
        return found ?? throw Changed();
    }

    private static TokenInfo ReadToken(Functions* api, uint slot)
    {
        const uint LoginRequired = 4, PinInitialized = 8, ProtectedPath = 0x100, TokenInitialized = 0x400;
        const uint FinalTry = 0x20000, Locked = 0x40000, ChangeRequired = 0x80000, ErrorState = 0x1000000;
        const uint Required = LoginRequired | PinInitialized | TokenInitialized, SignFlag = 0x800;
        TokenInfo token = default;
        Check(api->GetTokenInfo(slot, &token));
        var manufacturer = Field(token.Manufacturer, 32);
        var model = Field(token.Model, 16);
        if (!(manufacturer.SequenceEqual("SafeNet, Inc."u8) || manufacturer.SequenceEqual("SafeNet"u8) ||
              manufacturer.SequenceEqual("Thales"u8) || manufacturer.SequenceEqual("Gemalto"u8) ||
              manufacturer.SequenceEqual("Aladdin Knowledge Systems Ltd."u8)) ||
            !(model.SequenceEqual("eToken"u8) || model.SequenceEqual("eToken 5110"u8) ||
              model.SequenceEqual("eToken 5110 SC"u8)) || Field(token.Serial, 16).IsEmpty)
            throw Unsupported();
        if ((token.Flags & Locked) != 0) throw Blocked();
        if ((token.Flags & FinalTry) != 0)
            throw new CardException(CardErrorKind.UnsupportedToken, "SafeNet has one PIN attempt left. Check the token before continuing.");
        if ((token.Flags & Required) != Required || (token.Flags & (ProtectedPath | ChangeRequired | ErrorState)) != 0)
            throw Unsupported();
        MechanismInfo mechanism = default;
        if (api->GetMechanismInfo(slot, RsaPkcs, &mechanism) != Ok || (mechanism.Flags & SignFlag) == 0)
            throw Unsupported();
        return token;
    }

    private sealed record PublicCertificate(byte[] Der, byte[] Id);

    private readonly struct Session(Functions* api, uint slot, uint handle, string reader, TokenInfo original)
    {
        internal void RequireState(uint state)
        {
            SessionInfo session = default;
            Check(api->GetSessionInfo(handle, &session));
            if (session.Slot != slot || session.State != state || session.Flags != SerialSession)
                throw Changed();
        }

        internal List<PublicCertificate> PublicCertificates()
        {
            uint kind = CertificateObject, type = X509;
            byte yes = 1, no = 0;
            Attribute* template = stackalloc Attribute[]
            {
                new(Class, &kind, 4), new(CertificateType, &type, 4),
                new(Token, &yes, 1), new(Private, &no, 1),
            };
            var certificates = new List<PublicCertificate>();
            foreach (var cert in Find(template, 4))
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

        private List<uint> Find(Attribute* template, uint length)
        {
            Check(api->FindObjectsInit(handle, template, length));
            var objects = new List<uint>();
            uint end;
            try
            {
                while (true)
                {
                    uint obj = 0, count = 0;
                    Check(api->FindObjects(handle, &obj, 1, &count));
                    if (count == 0) break;
                    if (count != 1 || obj == 0 || objects.Count >= 64 || objects.Contains(obj)) throw Changed();
                    objects.Add(obj);
                }
            }
            finally { end = api->FindObjectsFinal(handle); }
            Check(end);
            return objects;
        }

        private byte[] Read(uint obj, uint type, int capacity)
        {
            var buffer = new byte[capacity];
            fixed (byte* bytes = buffer)
            {
                var attribute = new Attribute(type, bytes, (uint)capacity);
                var status = api->GetAttributeValue(handle, obj, &attribute, 1);
                if (type == Id && status == AttributeTypeInvalid) return [];
                Check(status);
                if (attribute.Length > capacity) throw Changed();
                return buffer[..(int)attribute.Length];
            }
        }

        private uint SigningKey(byte[] id)
        {
            uint kind = PrivateKey;
            byte yes = 1;
            fixed (byte* bytes = id)
            {
                Attribute* template = stackalloc Attribute[]
                {
                    new(Class, &kind, 4), new(Token, &yes, 1), new(Id, bytes, (uint)id.Length),
                };
                var keys = Find(template, 3);
                if (keys.Count != 1) throw Changed();
                var key = keys[0];
                var type = Read(key, KeyType, 4);
                if (type.Length != 4 || BitConverter.ToUInt32(type) != Rsa ||
                    Read(key, Private, 1) is not [1] || Read(key, CanSign, 1) is not [1]) throw Changed();
                return key;
            }
        }

        private void Login(string pin)
        {
            if (ReaderSlot(api, reader) != slot) throw Changed();
            var token = ReadToken(api, slot);
            var previous = original;
            if (!new ReadOnlySpan<byte>(token.Serial, 16).SequenceEqual(new ReadOnlySpan<byte>(previous.Serial, 16)))
                throw Changed();
            if (pin.Length < token.MinPin || pin.Length > token.MaxPin) throw InvalidPin();
            RequireState(PublicSession);
            Span<byte> encoded = stackalloc byte[pin.Length];
            try
            {
                Encoding.ASCII.GetBytes(pin, encoded);
                fixed (byte* data = encoded)
                {
                    var result = api->Login(handle, User, data, (uint)encoded.Length);
                    if (result is >= PinIncorrect and <= PinExpired)
                        throw new CardException(CardErrorKind.WrongPin, "SafeNet PIN rejected.");
                    if (result == PinLocked) throw Blocked();
                    if (result == AlreadyLoggedIn) throw Unsupported();
                    if (result != Ok) throw new CardException(CardErrorKind.CardNotResponding,
                        "SafeNet PIN outcome unknown. Stop and check the token before another attempt.");
                }
            }
            finally { CryptographicOperations.ZeroMemory(encoded); }
        }

        internal byte[] SignOnce(byte[] id, string pin, byte[] digestInfo)
        {
            var signature = new byte[512]; // RSA-2048/3072/4096, one C_Sign call with no length probe.
            uint length = (uint)signature.Length, logout;
            Login(pin);
            try
            {
                RequireState(UserSession);
                var key = SigningKey(id);
                var mechanism = new Mechanism { Type = RsaPkcs };
                Check(api->SignInit(handle, &mechanism, key));
                fixed (byte* input = digestInfo, output = signature)
                    Check(api->Sign(handle, input, (uint)digestInfo.Length, output, &length));
                if (length is not (256 or 384 or 512)) throw Changed();
            }
            finally { logout = api->Logout(handle); }
            Check(logout);
            return signature[..(int)length];
        }
    }

    // OASIS Cryptoki 2.40 §§2–3, CK_FUNCTION_LIST through C_Sign. On Windows CK_ULONG is
    // always 32 bits and structures use one-byte packing, including the function table.
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct Attribute(uint type, void* data, uint length)
    {
        public uint Type = type;
        public void* Data = data;
        public uint Length = length;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct Mechanism { public uint Type; public void* Parameter; public uint Length; }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct MechanismInfo { public uint MinBits, MaxBits, Flags; }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct SlotInfo
    {
        public fixed byte Description[64];
        public fixed byte Manufacturer[32];
        public uint Flags;
        public ushort HardwareVersion, FirmwareVersion;
    }

    [StructLayout(LayoutKind.Explicit, Size = 160)]
    private struct TokenInfo
    {
        [FieldOffset(32)] public fixed byte Manufacturer[32];
        [FieldOffset(64)] public fixed byte Model[16];
        [FieldOffset(80)] public fixed byte Serial[16];
        [FieldOffset(96)] public uint Flags;
        [FieldOffset(116)] public uint MaxPin;
        [FieldOffset(120)] public uint MinPin;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct SessionInfo { public uint Slot, State, Flags, DeviceError; }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct Functions
    {
        public byte Major, Minor;
        public delegate* unmanaged[Cdecl]<void*, uint> Initialize, FinalizeModule;
        public nint GetInfo, GetFunctionList;
        public delegate* unmanaged[Cdecl]<byte, uint*, uint*, uint> GetSlotList;
        public delegate* unmanaged[Cdecl]<uint, SlotInfo*, uint> GetSlotInfo;
        public delegate* unmanaged[Cdecl]<uint, TokenInfo*, uint> GetTokenInfo;
        public nint GetMechanismList;
        public delegate* unmanaged[Cdecl]<uint, uint, MechanismInfo*, uint> GetMechanismInfo;
        public nint InitToken, InitPin, SetPin;
        public delegate* unmanaged[Cdecl]<uint, uint, void*, void*, uint*, uint> OpenSession;
        public delegate* unmanaged[Cdecl]<uint, uint> CloseSession;
        public nint CloseAllSessions;
        public delegate* unmanaged[Cdecl]<uint, SessionInfo*, uint> GetSessionInfo;
        public nint GetOperationState, SetOperationState;
        public delegate* unmanaged[Cdecl]<uint, uint, byte*, uint, uint> Login;
        public delegate* unmanaged[Cdecl]<uint, uint> Logout;
        public nint CreateObject, CopyObject, DestroyObject, GetObjectSize;
        public delegate* unmanaged[Cdecl]<uint, uint, Attribute*, uint, uint> GetAttributeValue;
        public nint SetAttributeValue;
        public delegate* unmanaged[Cdecl]<uint, Attribute*, uint, uint> FindObjectsInit;
        public delegate* unmanaged[Cdecl]<uint, uint*, uint, uint*, uint> FindObjects;
        public delegate* unmanaged[Cdecl]<uint, uint> FindObjectsFinal;
        public nint EncryptInit, Encrypt, EncryptUpdate, EncryptFinal, DecryptInit, Decrypt, DecryptUpdate, DecryptFinal;
        public nint DigestInit, Digest, DigestUpdate, DigestKey, DigestFinal;
        public delegate* unmanaged[Cdecl]<uint, Mechanism*, uint, uint> SignInit;
        public delegate* unmanaged[Cdecl]<uint, byte*, uint, byte*, uint*, uint> Sign;

        public readonly bool Complete => Major is 2 or 3 && Initialize != null && FinalizeModule != null &&
            GetSlotList != null && GetSlotInfo != null && GetTokenInfo != null && GetMechanismInfo != null && OpenSession != null &&
            CloseSession != null && GetSessionInfo != null && Login != null && Logout != null &&
            GetAttributeValue != null && FindObjectsInit != null && FindObjects != null && FindObjectsFinal != null &&
            SignInit != null && Sign != null;
    }
}
