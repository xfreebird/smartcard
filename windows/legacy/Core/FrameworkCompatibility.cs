#if NETFRAMEWORK
global using Convert = MoldSign.Core.HexConversion;
global using Lock = System.Object;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace MoldSign.Core;

// Keep the shared code on the modern API surface. These adapters compile only into the CLR 4 build.
internal static class FrameworkCompatibility
{
    extension(ArgumentNullException)
    {
        public static void ThrowIfNull(object? value, [CallerArgumentExpression("value")] string? name = null)
        {
            if (value is null) throw new ArgumentNullException(name);
        }
    }

    extension(Encoding)
    {
        public static Encoding Latin1 => Encoding.GetEncoding(28591);
    }

    internal static int GetBytes(this Encoding encoding, string text, Span<byte> destination)
    {
        var result = encoding.GetBytes(text);
        try { result.AsSpan().CopyTo(destination); return result.Length; }
        finally { CryptographicOperations.ZeroMemory(result); }
    }

    extension(SHA256)
    {
        public static int HashSizeInBytes => 32;

        public static byte[] HashData(ReadOnlySpan<byte> data)
        {
            using var hash = SHA256.Create();
            var input = data.ToArray();
            try { return hash.ComputeHash(input); }
            finally { CryptographicOperations.ZeroMemory(input); }
        }

        public static int HashData(ReadOnlySpan<byte> data, Span<byte> destination)
        {
            var result = SHA256.HashData(data);
            try { result.AsSpan().CopyTo(destination); return result.Length; }
            finally { CryptographicOperations.ZeroMemory(result); }
        }
    }

    extension(SHA1)
    {
        public static byte[] HashData(byte[] data)
        {
            using var hash = SHA1.Create();
            return hash.ComputeHash(data);
        }

        public static int HashData(byte[] data, Span<byte> destination)
        {
            var result = SHA1.HashData(data);
            try { result.AsSpan().CopyTo(destination); return result.Length; }
            finally { CryptographicOperations.ZeroMemory(result); }
        }
    }

    extension(RandomNumberGenerator)
    {
        public static byte[] GetBytes(int count)
        {
            using var rng = RandomNumberGenerator.Create();
            var data = new byte[count];
            rng.GetBytes(data);
            return data;
        }
    }
}

// Unicode scalar iteration for PDF stamps, identity previews and phone display names.
internal readonly record struct Rune(int Value)
{
    public override string ToString() => char.ConvertFromUtf32(Value);
    internal static UnicodeCategory GetUnicodeCategory(Rune rune) =>
        CharUnicodeInfo.GetUnicodeCategory(rune.ToString(), 0);
}

internal static class HexConversion
{
    public static string ToBase64String(byte[] bytes) => System.Convert.ToBase64String(bytes);
    public static byte[] FromBase64String(string value) => System.Convert.FromBase64String(value);
    public static string ToHexStringLower(ReadOnlySpan<byte> data) => ToHexString(data).ToLowerInvariant();
    public static string ToHexString(ReadOnlySpan<byte> data)
    {
        const string digits = "0123456789ABCDEF";
        var chars = new char[checked(data.Length * 2)];
        for (var i = 0; i < data.Length; i++)
        {
            chars[2 * i] = digits[data[i] >> 4];
            chars[2 * i + 1] = digits[data[i] & 15];
        }
        return new string(chars);
    }

    public static byte[] FromHexString(string value)
    {
        static int Digit(char c) => c switch
        {
            >= '0' and <= '9' => c - '0',
            >= 'a' and <= 'f' => c - 'a' + 10,
            >= 'A' and <= 'F' => c - 'A' + 10,
            _ => throw new FormatException("Invalid hexadecimal digit.")
        };
        if ((value.Length & 1) != 0) throw new FormatException("Odd hex length.");
        var result = new byte[value.Length / 2];
        for (var i = 0; i < result.Length; i++)
            result[i] = (byte)((Digit(value[2 * i]) << 4) | Digit(value[2 * i + 1]));
        return result;
    }
}

internal static class CryptographicOperations
{
    [MethodImpl(MethodImplOptions.NoInlining | MethodImplOptions.NoOptimization)]
    public static void ZeroMemory(Span<byte> bytes) => bytes.Clear();

    [MethodImpl(MethodImplOptions.NoInlining | MethodImplOptions.NoOptimization)]
    public static bool FixedTimeEquals(ReadOnlySpan<byte> a, ReadOnlySpan<byte> b)
    {
        if (a.Length != b.Length) return false;
        var difference = 0;
        for (var i = 0; i < a.Length; i++) difference |= a[i] ^ b[i];
        return difference == 0;
    }
}

internal static class X509CertificateLoader
{
    public static X509Certificate2 LoadCertificate(byte[] der)
    {
        // Unlike LoadCertificate, the Framework constructor also accepts key containers.
        if (X509Certificate2.GetCertContentType(der) != X509ContentType.Cert)
            throw new CryptographicException("Expected a certificate.");
        var cert = new X509Certificate2(der);
        if (cert.RawData.AsSpan().SequenceEqual(der)) return cert;
        cert.Dispose();
        throw new CryptographicException("Expected an exact DER certificate.");
    }
}
#endif
