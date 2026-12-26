namespace MoldSign.Core;

public enum SigningStep
{
    Connecting, Authenticating, ReadingCertificate, VerifyingPin, Signing,
    Timestamping, Revocation, Writing, Done
}
