using System.Security.Cryptography;
#if LEGACY
using SigningService = MoldSign.Core.LegacySigningService;
#endif

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// One PDF of a local agent signed by the phone's card (PS-13, docs/15). The computer has already shown the
/// document and its owner approved it there; the phone now asks its owner again and takes the PIN. No card of
/// this computer is opened and no PIN is asked here.
/// </summary>
public sealed class PhoneAgentRequest(SigningService service, PhoneSignerComputerSession session, byte[] certificate)
{
    private readonly string _certificateSha256 = Convert.ToHexStringLower(SHA256.HashData(certificate));

    /// <param name="stage">The phone's stage for the status line; ends with null.</param>
    /// <param name="approved">
    /// Called once, when the phone's owner approved (the phone asks for the card, or the signature arrived).
    /// From then on the job is signing and its outcome is kept.
    /// </param>
    /// <param name="withdraw">
    /// The job stopped being authorized (cancelled by the agent, expired, the broker turned off). Honoured until
    /// <paramref name="approved"/>: the request is withdrawn from the phone and the call throws
    /// <see cref="OperationCanceledException"/>.
    /// </param>
    public byte[] SignPdf(byte[] pdf, string name, Action<PhoneSignerStage?> stage, Action approved,
                          CancellationToken withdraw = default) =>
        SignPdf(pdf, name, stage, approved, reason: null, withdraw);

    /// <summary>
    /// The same with a reason. The token is not optional here, so that a call with five arguments is always the
    /// one above, whatever its fifth argument is.
    /// </summary>
    /// <param name="reason">Written to the signature (/Reason); null = the standard one.</param>
    /// <param name="placement">The visible stamp the person approved on this computer; null = none.</param>
    public byte[] SignPdf(byte[] pdf, string name, Action<PhoneSignerStage?> stage, Action approved,
                          PdfSignatureReason? reason, CancellationToken withdraw, PdfStampPlacement? placement = null)
    {
        ArgumentNullException.ThrowIfNull(stage);
        ArgumentNullException.ThrowIfNull(approved);
        var batch = new PhoneSignerBatch([name]);
        var reported = 0;
        void Approved()
        {
            if (Interlocked.Exchange(ref reported, 1) == 0) approved();
        }
        using var pending = new CancellationTokenSource();
        using var registration = withdraw.Register(() =>
        {
            if (Volatile.Read(ref reported) == 0) pending.Cancel();
        });
        return service.SignPdfRemote(pdf, certificate, digestInfo =>
        {
            var place = batch.Next();
            var request = new PhoneSignerSignRequest(place.Batch, place.Index, place.Documents, _certificateSha256, digestInfo);
            try
            {
                var signature = session.SignAndWait(request, certificate, reached =>
                {
                    stage(reached);
                    if (reached is PhoneSignerStage.WaitingForCard or PhoneSignerStage.Signing) Approved();
                }, pending.Token);
                Approved();
                return signature;
            }
            finally
            {
                stage(null);
            }
        }, placement, reason);
    }
}

/// <summary>
/// What a local agent is told when its job went to the phone's card, in the approval broker's codes (docs/15).
/// The computer cannot see the card: a link lost after the request left, or a card error the phone could not
/// name, is <c>OUTCOME_UNKNOWN</c>, which an agent must never answer by sending the request again.
/// </summary>
public static class PhoneSignerAgentFailure
{
    /// <summary>Declined or stopped on the phone, or never answered there.</summary>
    public const string Cancelled = "USER_CANCELLED";

    public static string Code(PhoneSignerException error)
    {
        ArgumentNullException.ThrowIfNull(error);
        return error.Code switch
        {
            PhoneSignerFailureCode.Declined or PhoneSignerFailureCode.Cancelled => Cancelled,
            PhoneSignerFailureCode.Busy => "BUSY",
            PhoneSignerFailureCode.NoCard => "NO_CARD",
            PhoneSignerFailureCode.CardChanged => "CARD_CHANGED",
            PhoneSignerFailureCode.WrongPin => "PIN_INCORRECT",
            PhoneSignerFailureCode.PinBlocked => "PIN_BLOCKED",
            // Refused before the card was involved: the request, or the phone's version of the protocol.
            PhoneSignerFailureCode.InvalidRequest or PhoneSignerFailureCode.Unsupported or PhoneSignerFailureCode.WrongCode => "SIGNING_FAILED",
            _ => "OUTCOME_UNKNOWN",
        };
    }
}
