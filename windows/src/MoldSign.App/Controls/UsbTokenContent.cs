namespace MoldSign.App.Controls;

/// <summary>Display values for one physical token in the wallet, before or after certificate selection.</summary>
public sealed record UsbTokenContent(int CertificateCount, string CountLabel, string? Holder, string? Issuer,
    string? ExpiryDate, string IssuerLabel, string ValidUntilLabel, string Brand, string Product, string? ImagePath, string? Organization = null);
