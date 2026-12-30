namespace MoldSign.App.Controls;

/// <summary>Sizes of the wallet's face. On Sign nothing here depends on which card is shown or how many there are.</summary>
internal static class CardWalletLayout
{
    internal const double Pad = 4;
    /// <summary>The page dots, also when there is one card.</summary>
    internal const double DotsHeight = 22;
    /// <summary>The certificate picker, or the actions of the card in its place.</summary>
    internal const double PickerHeight = 44;
    internal const double PickerMargin = 6;

    /// <param name="steady">Sign: cards and tokens share one size, with room for a neighbour on each side.</param>
    internal static double FaceWidth(double outer, bool compact, bool steady, int cards, bool token)
    {
        var gutter = steady || cards > 1 ? Math.Min(steady ? 104 : 88, Math.Max(0, outer - 120)) : 8;
        var maximum = steady || token && (!compact || outer >= 420) ? 408 : compact ? 288 : 360;
        return Math.Max(1, Math.Floor(Math.Min(maximum, outer - gutter) - 2 * Pad));
    }
}
