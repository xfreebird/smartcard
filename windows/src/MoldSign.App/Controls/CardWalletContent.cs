namespace MoldSign.App.Controls;

public sealed record CertificateChoice(string Label, string Fingerprint, string FullFingerprint, bool Selected, Action Select);

public sealed record CardWalletContent(IReadOnlyList<IdentityCardContent> Items, int SelectedIndex,
    bool IsBusy, string PreviousLabel, string NextLabel, string SelectedLabel)
{
    public static CardWalletContent Empty { get; } = new([], 0, false, "", "", "");
    public IReadOnlyList<CertificateChoice> Certificates { get; init; } = [];
    public string CertificatePrompt { get; init; } = "";
    public int CardCount => Items.Count(item => item.IsCard);
}
