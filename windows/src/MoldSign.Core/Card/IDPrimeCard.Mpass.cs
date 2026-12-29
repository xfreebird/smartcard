namespace MoldSign.Core;

internal sealed partial class IDPrimeCard
{
    internal MpassSacNativeBinding MpassBinding(string reader, byte[] certificate)
    {
        var selected = Selected(certificate);
        if (_profile != IDPrimeProfile.Md940 || selected.PinReference != 0x11)
            throw new CardException(CardErrorKind.UnsupportedToken, "MPass SAC compatibility requires the selected md940 user PIN role. No PIN attempt was made.");
        return new(reader, (byte[])selected.Der.Clone(), (byte[])_atr.Clone(), _profile,
            selected.PinReference, selected.KeyReference, selected.Slot);
    }
}
