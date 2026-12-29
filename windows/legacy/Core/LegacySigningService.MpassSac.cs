namespace MoldSign.Core;

public sealed partial class LegacySigningService
{
    private volatile bool _mpassSac;
    public bool SafeNetMpassEnabled { get => _mpassSac; set => _mpassSac = value; }
    internal Func<MpassSacRequest, IMpassSacBackend>? SyntheticMpassSac { get; set; }
    internal bool MpassSacAvailable => NativeTokensEnabled && SafeNetMpassEnabled &&
        (SyntheticMpassSac != null || SafeNetClientProvider.ForMpass().MpassModuleAvailable);

    internal byte[] SignMpassSac(MpassSacRequest request, LegacyCertificate selected,
        Func<LegacyCertificate, string?> consent, CancellationToken cancellation)
    {
        request = request with { NativeEnabled = NativeTokensEnabled, ExplicitOptIn = SafeNetMpassEnabled };
        if (selected.Family != TokenFamily.IdPrime || selected.UsesSignaturePin ||
            !selected.MatchesDer(request.Certificate) || selected.Reader != request.Reader) throw Changed();
        return WithReaderGate(cancellation, () =>
        {
            var credential = selected.ForMpassCredential();
            var authorityVault = PinVault is { Available: true } vault ? vault : null;
            var authority = authorityVault?.BatchEpoch(credential, create: true);
            bool CurrentAuthority() => authorityVault == null || authority != null && authorityVault.BatchEpoch(credential, create: false) == authority;
            var backend = SyntheticMpassSac?.Invoke(request) ?? new MpassBackend(this, request, selected);
            string? supplied = null;
            try
            {
                return MpassSacOperation.Run(request, backend, _ => supplied = consent(credential), (bytes, sign) =>
                    _xades.Sign(["authentication.txt"], XadesFormat.T, XadesPackaging.Enveloping,
                        request.Certificate, [_issuer, _root], sign, digestAlgorithm: "SHA-1", capturedFiles: [bytes]), cancellation, CurrentAuthority,
                    (succeeded, sent) =>
                    {
                        if (succeeded && supplied != null) authorityVault?.Confirm(credential, supplied);
                        else authorityVault?.Failed(credential, sent);
                    });
            }
            finally { supplied = null; authorityVault?.ClearPending(credential); }
        });
    }

    private sealed class MpassBackend(LegacySigningService owner, MpassSacRequest request, LegacyCertificate selected) : IMpassSacBackend
    {
        private readonly SafeNetClientProvider _provider = SafeNetClientProvider.ForMpass();
        public bool IsEnabled => owner.NativeTokensEnabled && owner.SafeNetMpassEnabled;
        public bool ApprovedModuleAvailable => _provider.MpassModuleAvailable;
        public MpassSacNativeBinding ReadNativeBinding()
        {
            if (!IsEnabled) throw Unsupported();
            using var transport = owner._connect(request.Reader);
            if (!transport.IsLocalReader || transport.ReaderName != request.Reader || !selected.MatchesAtr(transport.Atr) ||
                TokenRecognizer.IDPrimeProfileFor(transport.Atr) != IDPrimeProfile.Md940) throw Changed();
            var token = new IDPrimeCard(transport, owner.NativeTokensEnabled, owner._issuer, owner._root);
            if (!selected.SameDevice(token) || !IsCurrentlyValid(selected)) throw Changed();
            return token.MpassBinding(request.Reader, request.Certificate);
        } // The public native transport is closed before SAC owns any session.
        public MpassSacProviderBinding ReadProviderBinding() => _provider.MpassBinding(request.Reader, request.Certificate);
        public byte[] SignOnce(MpassSacProviderBinding expected, byte[] info, string pin, Action beforePin) =>
            _provider.SignMpassOnce(expected, info, pin, beforePin);
    }
}
