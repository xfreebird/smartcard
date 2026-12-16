using System.Security.Cryptography;

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// The card at a connected phone, offered to web pages (PS-08, spec/phone-signer.md §5). The phone is told which
/// site asks and shows it on its approval; one approval and one PIN entry there serve the documents of one portal
/// batch. Nothing is asked on the computer and no PIN exists here.
/// </summary>
public static class PhoneBridgeCard
{
    /// <param name="stage">Where the phone is with the request; null when it has answered.</param>
    public static BridgeRemoteCard For(PhoneSignerComputerSession session, CertificateSummary certificate,
                                       Action<PhoneSignerStage?> stage)
    {
        var der = certificate.Der;
        var sha256 = Convert.ToHexStringLower(SHA256.HashData(der));
        return new BridgeRemoteCard(certificate, (digestInfo, request) =>
        {
            try
            {
                // A page hands over one document per request and its batch is not known in advance: every request
                // names its own document.
                var ask = new PhoneSignerSignRequest(request.Batch, 0, [request.Document], sha256, digestInfo,
                                                     origin: request.Origin);
                return session.SignAndWait(ask, der, reached => stage(reached));
            }
            finally
            {
                stage(null);
            }
        });
    }

    /// <summary>What a page is told when the phone cannot sign: plain words, like the reader's errors.</summary>
    public static string Message(Exception error) => error switch
    {
        PhoneSignerException { Code: PhoneSignerFailureCode.Declined or PhoneSignerFailureCode.Cancelled } => "Signing cancelled",
        PhoneSignerException { Code: PhoneSignerFailureCode.ConnectionLost } => "The phone that holds the card is not connected",
        PhoneSignerException { Code: PhoneSignerFailureCode.Busy } => "The phone is busy with another card operation",
        PhoneSignerException { Code: PhoneSignerFailureCode.NoCard } => "No card is chosen on the phone",
        PhoneSignerException { Code: PhoneSignerFailureCode.Unsupported or PhoneSignerFailureCode.InvalidRequest } =>
            "The app on the phone cannot sign this request",
        PhoneSignerException => "Signing on the phone failed",
        _ => error.Message,
    };
}
