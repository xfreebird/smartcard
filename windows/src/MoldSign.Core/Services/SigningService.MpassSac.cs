namespace MoldSign.Core;

public sealed partial class SigningService
{
    // Owner override (2026-12-30): the gated SafeNet MPass operation defaults ON for hardware
    // validation. It still never enables general SHA-1 signing or the original Java token driver.
    private volatile bool _mpassSac = true;
    public bool SafeNetMpassEnabled { get => _mpassSac; set => _mpassSac = value; }
    internal Func<MpassSacRequest, IMpassSacBackend>? SyntheticMpassSac { get; set; }
    internal bool MpassSacAvailable => NativeTokensEnabled && SafeNetMpassEnabled &&
        (SyntheticMpassSac is not null || SafeNetClientProvider.ForMpass().MpassModuleAvailable);

    /// <summary>
    /// Route the gated MPass login through the installed SafeNet client instead of the native
    /// driver-free SHA-1 path. Native is preferred; this preserves the installed route for hosts
    /// that have not accepted native SHA-1.
    /// </summary>
    public bool PrefersInstalledIDPrimeMPass { get; set; }

    /// <summary>Whether an installed MPass provider exists (the alternative to the native route).</summary>
    internal bool MpassProviderAvailable => SyntheticMpassSac is not null || SafeNetClientProvider.ForMpass().MpassModuleAvailable;

    internal byte[] SignMpassSac(MpassSacRequest request, ConsentProvider consent, CancellationToken cancellation)
    {
        request = request with { NativeEnabled = NativeTokensEnabled, ExplicitOptIn = SafeNetMpassEnabled };
        lock (s_cardLock)
        {
            var backend = SyntheticMpassSac?.Invoke(request) ?? new MpassBackend(this, request);
            var summary = CertificateSummary.FromDer(request.Certificate) with { IsIDPrime = true, UsesSignaturePin = false };
            ConsentResult? decision = null;
            return MpassSacOperation.Run(request, backend, review =>
            {
                var answer = consent(new ConsentRequest
                {
                    Requester = review.Origin, Certificate = summary, Format = "XAdES-T (SHA-1)", UsesMpassSac = true,
                    Documents = ["authentication.txt · " + review.Length + " B · SHA-256 " + review.DocumentSha256,
                        "SHA-256 " + summary.Sha256],
                });
                decision = answer;
                cancellation.ThrowIfCancellationRequested();
                return answer.MayUsePin ? answer.Pin : null;
            }, (bytes, sign) =>
            {
                // The data endpoint never accepts a caller's path. This is the existing private XAdES workspace.
                var folder = Directory.CreateTempSubdirectory("MoldSign-MPass-");
                try
                {
                    var input = Path.Combine(folder.FullName, "authentication.txt");
                    File.WriteAllBytes(input, bytes);
                    return _xades.Sign([input], XadesFormat.T, XadesPackaging.Enveloping, request.Certificate,
                        ChainCertificates.All, sign, digestAlgorithm: "SHA-1");
                }
                finally { folder.Delete(recursive: true); }
            }, cancellation, () => decision is null || decision.MayUsePin,
                (succeeded, sent) => { if (decision is not null) NotifyTokenPin(decision, new(summary, succeeded, sent)); });
        }
    }

    private sealed class MpassBackend(SigningService owner, MpassSacRequest request) : IMpassSacBackend
    {
        private readonly SafeNetClientProvider _provider = SafeNetClientProvider.ForMpass();
        public bool IsEnabled => owner.NativeTokensEnabled && owner.SafeNetMpassEnabled;
        public bool ApprovedModuleAvailable => _provider.MpassModuleAvailable;
        public MpassSacNativeBinding ReadNativeBinding() => owner.WithCard(request.Reader, card =>
        {
            if (card.Token is not IDPrimeCard idPrime) throw new CardException(CardErrorKind.UnsupportedToken, "Select an md940 user-PIN certificate.");
            return idPrime.MpassBinding(request.Reader, request.Certificate);
        }, nativeTokenLocalOnly: true); // The public PC/SC connection is disposed before the provider is entered.
        public MpassSacProviderBinding ReadProviderBinding() => _provider.MpassBinding(request.Reader, request.Certificate);
        public byte[] SignOnce(MpassSacProviderBinding expected, byte[] info, string pin, Action beforePin) =>
            _provider.SignMpassOnce(expected, info, pin, beforePin);
    }
}
