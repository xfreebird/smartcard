using System.Text.Json;
using System.Text.Json.Nodes;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Desktop.PhoneSigner;

/// <summary>
/// The computer's phone-signer key and paired phones in one folder of the user's profile: <c>identity.bin</c>
/// (the key, sealed by <c>protect</c>, which binds it to this user on this device) and <c>phones.json</c>
/// (public material only: each phone's public key, name, pairing date and last announced certificate).
/// </summary>
public sealed class PhoneSignerFileStore(string directory, Func<byte[], byte[]> protect, Func<byte[], byte[]> unprotect)
    : IPhoneSignerStore
{
    private readonly Lock _lock = new();
    private PhoneSignerIdentityKey? _identity;

    private string KeyPath => Path.Combine(directory, "identity.bin");
    private string PeersPath => Path.Combine(directory, "phones.json");

    public IReadOnlyList<PhoneSignerPeer> Peers
    {
        get
        {
            try
            {
                if (JsonNode.Parse(File.ReadAllText(PeersPath)) is not JsonArray list) return [];
                var peers = new List<PhoneSignerPeer>();
                foreach (var entry in list.OfType<JsonObject>())
                {
                    var key = Convert.FromBase64String((string?)entry["key"] ?? "");
                    if (!PhoneSignerPrimitives.IsPoint(key) || (string?)entry["name"] is not { Length: > 0 } name) continue;
                    var certificate = (string?)entry["certificate"] is { } der ? Convert.FromBase64String(der) : null;
                    peers.Add(new PhoneSignerPeer(key, name, DateTimeOffset.FromUnixTimeSeconds((long?)entry["pairedAt"] ?? 0), certificate,
                        certificate is null ? null : TokenFamilies.FromId((string?)entry["token"])));
                }
                return peers;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or FormatException
                                          or InvalidOperationException or ArgumentException)
            {
                return [];
            }
        }
    }

    public void Save(IReadOnlyList<PhoneSignerPeer> peers)
    {
        var list = new JsonArray();
        foreach (var peer in peers)
        {
            var entry = new JsonObject
            {
                ["key"] = Convert.ToBase64String(peer.Key), ["name"] = peer.Name, ["pairedAt"] = peer.PairedAt.ToUnixTimeSeconds(),
            };
            if (peer.Certificate is { } certificate) entry["certificate"] = Convert.ToBase64String(certificate);
            if (peer.Certificate is not null && peer.Token is { } token) entry["token"] = token.Id();
            list.Add(entry);
        }
        try
        {
            Directory.CreateDirectory(directory);
            WriteAtomically(PeersPath, System.Text.Encoding.UTF8.GetBytes(list.ToJsonString()));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            // The pairing still works until the app closes; the phone will have to be connected again.
        }
    }

    public PhoneSignerIdentityKey? Identity()
    {
        lock (_lock)
        {
            if (_identity is not null) return _identity;
            try
            {
                if (File.Exists(KeyPath)) return _identity = new PhoneSignerIdentityKey(unprotect(File.ReadAllBytes(KeyPath)));
            }
            catch (Exception)
            {
                // Unreadable (another user's file, a restored profile): the phones paired with it are lost with it.
                Save([]);
            }
            try
            {
                var created = new PhoneSignerIdentityKey();
                Directory.CreateDirectory(directory);
                WriteAtomically(KeyPath, protect(created.Export()));
                return _identity = created;
            }
            catch (Exception)
            {
                return null;
            }
        }
    }

    public void Reset()
    {
        lock (_lock)
        {
            _identity = null;
            foreach (var path in (string[])[KeyPath, PeersPath])
            {
                try
                {
                    File.Delete(path);
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException)
                {
                }
            }
        }
    }

    private static void WriteAtomically(string path, byte[] bytes)
    {
        var temporary = path + ".tmp";
        File.WriteAllBytes(temporary, bytes);
        File.Move(temporary, path, overwrite: true);
    }
}
