#if NETFRAMEWORK
using System.Security.Cryptography;

namespace MoldSign.Core;

// Framework has the same block ciphers, but only the ICryptoTransform interface.
// Keep the protocol, padding, counters and MAC construction in the shared drivers.
internal static class BlockCiphers
{
    internal static byte[] EncryptEcb(this Aes aes, ReadOnlySpan<byte> data, PaddingMode padding) =>
        Transform(aes, data, CipherMode.ECB, default, padding, encrypt: true);

    internal static void EncryptEcb(this Aes aes, ReadOnlySpan<byte> data, Span<byte> destination, PaddingMode padding)
    {
        var result = aes.EncryptEcb(data, padding);
        try { result.AsSpan().CopyTo(destination); }
        finally { CryptographicOperations.ZeroMemory(result); }
    }

    internal static byte[] EncryptCbc(this SymmetricAlgorithm cipher, ReadOnlySpan<byte> data,
        ReadOnlySpan<byte> iv, PaddingMode padding) => Transform(cipher, data, CipherMode.CBC, iv, padding, encrypt: true);

    internal static byte[] DecryptCbc(this SymmetricAlgorithm cipher, ReadOnlySpan<byte> data, ReadOnlySpan<byte> iv,
        PaddingMode padding) => Transform(cipher, data, CipherMode.CBC, iv, padding, encrypt: false);

    private static byte[] Transform(SymmetricAlgorithm cipher, ReadOnlySpan<byte> data, CipherMode mode,
        ReadOnlySpan<byte> iv, PaddingMode padding, bool encrypt)
    {
        cipher.Mode = mode;
        cipher.Padding = padding;
        if (mode == CipherMode.CBC) cipher.IV = iv.ToArray();
        using var transform = encrypt ? cipher.CreateEncryptor() : cipher.CreateDecryptor();
        var input = data.ToArray();
        try { return transform.TransformFinalBlock(input, 0, input.Length); }
        finally { CryptographicOperations.ZeroMemory(input); }
    }
}
#endif
