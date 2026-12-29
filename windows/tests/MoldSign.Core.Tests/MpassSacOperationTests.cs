using System.Security.Cryptography;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class MpassSacOperationTests
{
    private static MpassSacRequest Request(TestIdentity identity) => new("https://mpass.gov.md", "/sign/data", "Text",
        "Embedded", "XAdES-T", "SHA-1", "Fictional md940", identity.Certificate, [1, 2, 3], true, true);
    private static byte[] Info(byte[] data) => [.. Hex.Decode("3021300906052B0E03021A05000414"), .. SHA1.HashData(data)];
    private static byte[] Format(byte[] data, Func<byte[], byte[]> sign) => sign(Info(data));

    [Fact]
    public void Scope_never_grants_another_origin_operation_digest_source_or_website_PIN()
    {
        using var identity = new TestIdentity();
        var allowed = Request(identity);
        var refused = new[]
        {
            allowed with { Origin = "http://mpass.gov.md" }, allowed with { Origin = "https://mpass.gov.md:443" },
            allowed with { Origin = "https://msign.gov.md" }, allowed with { Path = "/sign/file" },
            allowed with { ContentType = "Xml" }, allowed with { Packaging = "Detached" },
            allowed with { Format = "XAdES-BES" }, allowed with { Algorithm = "SHA-256" },
            allowed with { Algorithm = "SHA1" }, allowed with { NativeEnabled = false },
            allowed with { ExplicitOptIn = false }, allowed with { HasPinField = true },
            allowed with { SecureLocalRequest = false }, allowed with { ExplicitWireFields = false },
            allowed with { Remote = true }, allowed with { FileRequest = true }, allowed with { Batch = true },
            allowed with { Certificate = [] }, allowed with { Document = [] }
        };
        foreach (var request in refused)
        {
            var backend = new Backend(identity);
            Assert.Throws<CardException>(() => MpassSacOperation.Run(request, backend, _ => throw new InvalidOperationException(), Format));
            Assert.Equal(0, backend.NativeReads + backend.ProviderReads + backend.SignCalls);
        }
    }

    [Fact]
    public void Missing_module_and_refused_review_do_not_dispatch_PIN_or_load_a_saved_credential()
    {
        using var identity = new TestIdentity();
        var missing = new Backend(identity) { ApprovedModuleAvailable = false };
        Assert.Contains("No PIN attempt", Assert.Throws<CardException>(() =>
            MpassSacOperation.Run(Request(identity), missing, _ => throw new InvalidOperationException(), Format)).Message);
        Assert.Equal(0, missing.NativeReads + missing.ProviderReads + missing.SignCalls);
        var backend = new Backend(identity);
        Assert.Throws<OperationCanceledException>(() => MpassSacOperation.Run(Request(identity), backend, review =>
        {
            Assert.Equal("https://mpass.gov.md", review.Origin);
            Assert.Equal("user", review.Role);
            Assert.Equal("installed-sac-mpass", review.Source);
            Assert.Equal(identity.Certificate, review.Certificate);
            return null;
        }, Format));
        Assert.Equal(1, backend.NativeReads);
        Assert.Equal(1, backend.ProviderReads);
        Assert.Equal(0, backend.SignCalls);
    }

    [Fact]
    public void Only_live_md940_user_role_and_unchanged_native_key_and_provider_binding_reach_PIN()
    {
        using var identity = new TestIdentity();
        foreach (var change in new[] { "signature", "profile", "key", "certificate", "serial", "provider-key" })
        {
            var backend = new Backend(identity) { Change = change };
            Assert.Throws<CardException>(() => MpassSacOperation.Run(Request(identity), backend, _ => "0000", Format));
            Assert.Equal(0, backend.SignCalls);
        }
        var signatureAtPrep = new Backend(identity) { SignatureAtPrep = true };
        Assert.Throws<CardException>(() => MpassSacOperation.Run(Request(identity), signatureAtPrep, _ => throw new InvalidOperationException(), Format));
        Assert.Equal(0, signatureAtPrep.ProviderReads + signatureAtPrep.SignCalls);
    }

    [Fact]
    public void Cancellation_or_switch_off_after_review_stops_before_an_attempt()
    {
        using var identity = new TestIdentity();
        using var cancellation = new CancellationTokenSource();
        var cancelled = new Backend(identity);
        Assert.Throws<OperationCanceledException>(() => MpassSacOperation.Run(Request(identity), cancelled, _ =>
        { cancellation.Cancel(); return "0000"; }, Format, cancellation.Token));
        Assert.Equal(0, cancelled.SignCalls);
        var disabled = new Backend(identity);
        Assert.Throws<CardException>(() => MpassSacOperation.Run(Request(identity), disabled, _ =>
        { disabled.IsEnabled = false; return "0000"; }, Format));
        Assert.Equal(0, disabled.SignCalls);
    }

    [Fact]
    public void One_fresh_manual_approval_accepts_only_the_verified_signature()
    {
        using var identity = new TestIdentity();
        var backend = new Backend(identity);
        var approvals = 0;
        var signature = MpassSacOperation.Run(Request(identity), backend, _ => { approvals++; return "0000"; }, Format);
        Assert.True(identity.Key.VerifyHash(SHA1.HashData(new byte[] { 1, 2, 3 }), signature, HashAlgorithmName.SHA1, RSASignaturePadding.Pkcs1));
        Assert.Equal(1, approvals);
        Assert.Equal(1, backend.SignCalls);
        Assert.Equal(2, backend.NativeReads);
        Assert.Equal(2, backend.ProviderReads);
    }

    [Fact]
    public void Unknown_or_invalid_result_is_one_shot_with_stop_guidance()
    {
        using var identity = new TestIdentity();
        foreach (var mode in new[] { "unknown", "invalid" })
        {
            var backend = new Backend(identity) { Outcome = mode };
            var error = Assert.Throws<CardException>(() => MpassSacOperation.Run(Request(identity), backend, _ => "0000", Format));
            Assert.Equal(MpassSacOperation.UnknownOutcome, error.Message);
            Assert.DoesNotContain("try again", error.Message, StringComparison.OrdinalIgnoreCase);
            Assert.Equal(1, backend.SignCalls);
        }
    }

    [Fact]
    public void Formatter_cannot_get_another_digest_or_second_signature()
    {
        using var identity = new TestIdentity();
        var otherDigest = new Backend(identity);
        Assert.Throws<CardException>(() => MpassSacOperation.Run(Request(identity), otherDigest, _ => throw new InvalidOperationException(),
            (data, sign) => sign(DigestInfo.Sha256(data))));
        Assert.Equal(0, otherDigest.SignCalls);
        var repeated = new Backend(identity);
        Assert.Throws<CardException>(() => MpassSacOperation.Run(Request(identity), repeated, _ => "0000", (data, sign) =>
        { sign(Info(data)); return sign(Info(data)); }));
        Assert.Equal(1, repeated.SignCalls);
    }

    internal sealed class Backend(TestIdentity identity, string reader = "Fictional md940") : IMpassSacBackend
    {
        public bool IsEnabled { get; set; } = true;
        public bool ApprovedModuleAvailable { get; set; } = true;
        internal int NativeReads, ProviderReads, SignCalls;
        internal string? Change, Outcome;
        internal bool SignatureAtPrep;
        public MpassSacNativeBinding ReadNativeBinding()
        {
            NativeReads++;
            var result = new MpassSacNativeBinding(reader, identity.Certificate,
                Hex.Decode("3BFF0000008131004380318065B085000000120FFE82900000"), IDPrimeProfile.Md940,
                SignatureAtPrep ? (byte)0x83 : (byte)0x11, 0x35, 7);
            if (NativeReads != 2) return result;
            return Change switch
            {
                "signature" => result with { PinReference = 0x83 }, "profile" => result with { Profile = IDPrimeProfile.Md930 },
                "key" => result with { KeyReference = 0x36 }, "certificate" => result with { Certificate = [1, 2] }, _ => result
            };
        }
        public MpassSacProviderBinding ReadProviderBinding()
        {
            ProviderReads++;
            return new(reader, identity.Certificate,
                Enumerable.Repeat(ProviderReads == 2 && Change == "serial" ? (byte)2 : (byte)1, 16).ToArray(),
                ProviderReads == 2 && Change == "provider-key" ? [2] : [1]);
        }
        public byte[] SignOnce(MpassSacProviderBinding expected, byte[] info, string manualPin, Action beforePin)
        {
            beforePin();
            SignCalls++;
            Assert.Equal("0000", manualPin);
            if (Outcome == "unknown") throw new IOException();
            if (Outcome == "wrong") throw new CardException(CardErrorKind.WrongPin, "Synthetic wrong provider PIN.");
            if (Outcome == "blocked") throw new CardException(CardErrorKind.PinBlocked, "Synthetic blocked provider PIN.");
            return Outcome == "invalid" ? new byte[256] : identity.Key.SignHash(info.AsSpan(15).ToArray(), HashAlgorithmName.SHA1, RSASignaturePadding.Pkcs1);
        }
    }
}
