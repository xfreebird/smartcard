using System.Security.Cryptography;
using static MoldSign.Core.Tests.IdentityFixtures;

namespace MoldSign.Core.Tests;

/// <summary>Port of the Swift core's IdentityDocumentIntegrityTests: consistency with the embedded signer, not country trust.</summary>
public class IdentityDocumentIntegrityTests
{
    private static void Verify(byte[] sod, byte[]? dg1 = null, byte[]? dg2 = null, bool details = true, byte[]? dg11 = null) =>
        IdentityDocumentIntegrity.Verify(sod, dg1 ?? Group1, dg2 ?? Group2, details ? dg11 ?? Group11 : null);

    private static void Refused(Action action) => Assert.Throws<IdentityDocumentException>(action);

    [Fact]
    public void AcceptsAnOpenSslSignerNamedByKeyIdentifierWithAndWithoutDetails()
    {
        Verify(SecurityObject);
        Verify(SecurityObject, details: false);
    }

    [Fact]
    public void EverySuppliedGroupMustMatch()
    {
        Refused(() => Verify(SecurityObject, dg1: Hex.Decode("6103010204")));
        Refused(() => Verify(SecurityObject, dg2: Hex.Decode("750401020305"), details: false));
        Refused(() => Verify(SecurityObject, dg11: Hex.Decode("6B03040507")));
    }

    [Fact]
    public void AChangedSignatureOrSignedObjectFails()
    {
        var signature = (byte[])SecurityObject.Clone();
        signature[^1] ^= 1;
        Refused(() => Verify(signature));

        var changed = Hex.Decode("750401020305");
        var replaced = (byte[])SecurityObject.Clone();
        SHA256.HashData(changed).CopyTo(replaced, IndexOf(replaced, SHA256.HashData(Group2)));
        Refused(() => Verify(replaced, dg2: changed));
    }

    [Fact]
    public void RefusesTruncationAndInvalidFraming()
    {
        for (var count = 0; count < SecurityObject.Length; count++) Refused(() => Verify(SecurityObject[..count]));
        foreach (var bad in (byte[][])[[.. SecurityObject, 0], [0x77, 0x80, .. SecurityObject, 0, 0], [0x77, 0x83, 0, .. SecurityObject[2..]],
                     Hex.Decode("778400000000"), new byte[65_537]])
            Refused(() => Verify(bad));
    }

    private static readonly (int, byte[])[] s_all = [(1, Group1), (2, Group2), (11, Group11)];

    [Fact]
    public void IssuerAndSerialSelectExactlyOneSigner()
    {
        using var card = new TestCard("CN=Synthetic signer");
        using var other = new TestCard("CN=Other synthetic signer");
        Verify(Sign(card, s_all));
        Verify(Sign(card, s_all, certificates: [other.Certificate, card.Certificate]));
        Refused(() => Verify(Sign(card, s_all, certificates: [other.Certificate])));
        Refused(() => Verify(Sign(card, s_all, certificates: [card.Certificate, card.Certificate])));
        Refused(() => Verify(Sign(card, s_all, wrongSerial: true)));
    }

    [Fact]
    public void SignedButMalformedStructuresAreRefused()
    {
        using var card = new TestCard("CN=Synthetic signer");
        Refused(() => Verify(Sign(card, s_all, contentType: SigningAsn.DataOid)));
        Refused(() => Verify(Sign(card, s_all, attributeType: SigningAsn.DataOid)));
        Refused(() => Verify(Sign(card, s_all, duplicateDigest: true)));
        Refused(() => Verify(Sign(card, s_all, omitVersion: true)));
        Refused(() => Verify(Sign(card, [.. s_all, (11, Group11)])));
        Refused(() => Verify(Sign(card, [.. s_all, (17, Group11)])));
        Refused(() => Verify(Sign(card, [(1, Group1), (11, Group11)])));
        Refused(() => Verify(Sign(card, [(2, Group2), (11, Group11)])));
        var basic = Sign(card, [(1, Group1), (2, Group2)]);
        Refused(() => Verify(basic));
        Verify(basic, details: false);
    }
}
