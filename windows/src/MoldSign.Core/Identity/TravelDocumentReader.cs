using System.Security.Cryptography;

namespace MoldSign.Core;

public enum TravelDocumentFailure
{
    /// <summary>The document number or a date cannot be used. Nothing was sent to the card.</summary>
    InvalidInput,
    /// <summary>This card has no travel-document application the reader can open.</summary>
    ApplicationUnavailable,
    /// <summary>The reader or the card went away.</summary>
    ConnectionLost,
    /// <summary>Another program holds the reader.</summary>
    ReaderBusy,
    /// <summary>The card refused the printed details. One attempt was made; it is never repeated automatically.</summary>
    AuthenticationFailed,
    InvalidResponse,
    FileUnavailable,
    InvalidDocument,
    /// <summary>The card in the reader is not the one the person selected.</summary>
    WrongCard,
    /// <summary>The files do not agree with the document signer's statement on the chip.</summary>
    IntegrityFailed,
}

/// <summary>A read that ended without a document. The message is a code word; it never carries document data.</summary>
public sealed class TravelDocumentException(TravelDocumentFailure failure) : Exception(failure.ToString())
{
    public TravelDocumentFailure Failure { get; } = failure;
}

/// <summary>
/// The travel-document application has its own access control, independent of the signing PIN. The caller owns the
/// connection: reset it before the call, dispose it after. Each explicit read starts a fresh session. No
/// authentication or read command is retried.
/// </summary>
public static class TravelDocumentReader
{
    /// <summary>MRZ document number (up to nine characters) and the two YYMMDD fields, without check digits.</summary>
    public static bool ValidInput(string documentNumber, string birthDate, string expiryDate)
    {
        using var access = BacAccess.Create(documentNumber, birthDate, expiryDate);
        return access is not null;
    }

    /// <summary>
    /// One session: authenticates once, reads EF.SOD, DG1, DG2 and DG11 (if present), checks that the files agree
    /// with the document signer on the chip, and parses them. Sends no PIN. Blocks the calling thread.
    /// </summary>
    /// <exception cref="TravelDocumentException"/>
    /// <exception cref="OperationCanceledException"/>
    public static IdentityDocument Read(ICardTransport transport, string documentNumber, string birthDate, string expiryDate,
                                        CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(transport);
        // This public entry point does not pass through the signing service's device-family guard.
        if (TokenRecognizer.Family(transport.Atr) is not null)
            throw new TravelDocumentException(TravelDocumentFailure.ApplicationUnavailable);
        using var access = BacAccess.Create(documentNumber, birthDate, expiryDate)
            ?? throw new TravelDocumentException(TravelDocumentFailure.InvalidInput);
        var random = RandomNumberGenerator.GetBytes(24);
        byte[]? dg1 = null, dg2 = null, dg11 = null;
        try
        {
            using var session = BacSession.Open(transport, access, random, cancellationToken);
            var sod = Required(session.File(BacFile.SecurityObject));
            dg1 = Required(session.File(BacFile.MachineReadableZone));
            dg2 = Required(session.File(BacFile.Face));
            dg11 = session.File(BacFile.PersonalDetails);
            cancellationToken.ThrowIfCancellationRequested();
            try
            {
                IdentityDocumentIntegrity.Verify(sod, dg1, dg2, dg11);
            }
            catch (IdentityDocumentException)
            {
                throw new TravelDocumentException(TravelDocumentFailure.IntegrityFailed);
            }
            IdentityDocument document;
            try
            {
                document = new IdentityDocument(dg1, dg2, dg11);
            }
            catch (IdentityDocumentException)
            {
                throw new TravelDocumentException(TravelDocumentFailure.InvalidDocument);
            }
            return document.DocumentNumber == access.Number && document.BirthDate == birthDate && document.ExpiryDate == expiryDate
                ? document
                : throw new TravelDocumentException(TravelDocumentFailure.InvalidDocument);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(random);
            CryptographicOperations.ZeroMemory(dg1);
            CryptographicOperations.ZeroMemory(dg2);
            CryptographicOperations.ZeroMemory(dg11);
        }
    }

    private static byte[] Required(byte[]? file) => file ?? throw new TravelDocumentException(TravelDocumentFailure.FileUnavailable);
}
