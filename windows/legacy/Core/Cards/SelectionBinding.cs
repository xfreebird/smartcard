using System.Security.Cryptography;

namespace MoldSign.Core;

// The desktop releases the reader after populating the certificate list. Keep only
// the selected public key mapping or a process-local client tag across that gap.
// The shared drivers check the live binding again after consent, just before login.
internal sealed partial class EPass2003Card
{
    internal Func<IUsbSigningToken?, bool> Bind(byte[] der)
    {
        var identity = _identities.Single(c => c.Matches(der));
        return candidate => candidate is EPass2003Card current && current._identities.Any(identity.SameBinding);
    }
}

internal sealed partial class IDPrimeCard
{
    internal Func<IUsbSigningToken?, bool> Bind(byte[] der)
    {
        var identity = Selected(der);
        return candidate => candidate is IDPrimeCard current && current._choices.Any(identity.SameBinding);
    }
}

internal sealed partial class InstalledClientToken
{
    private static readonly byte[] TagKey = RandomNumberGenerator.GetBytes(32);

    private byte[] SelectionTag()
    {
        using var hmac = new HMACSHA256(TagKey);
        return hmac.ComputeHash(_serial);
    }

    internal Func<IUsbSigningToken?, bool> Bind()
    {
        var tag = SelectionTag();
        return candidate => candidate is InstalledClientToken current &&
            CryptographicOperations.FixedTimeEquals(tag, current.SelectionTag());
    }
}
