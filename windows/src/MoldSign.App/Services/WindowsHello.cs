using Windows.Security.Credentials.UI;

namespace MoldSign.App.Services;

/// <summary>The person confirms with Windows Hello or the device PIN before something saved is opened.</summary>
internal static class WindowsHello
{
    /// <summary>
    /// True once confirmed, false when it is not set up or refused. Cancelling throws: it ends what was asked for
    /// instead of leading to another prompt.
    /// </summary>
    /// <param name="ownerWindow">HWND that owns the prompt (0 = none); without one it can open behind the app.</param>
    internal static async Task<bool> ConfirmAsync(nint ownerWindow, string reason)
    {
        if (!await IsAvailableAsync()) return false;
        var result = ownerWindow != 0
            ? await UserConsentVerifierInterop.RequestVerificationForWindowAsync(ownerWindow, reason)
            : await UserConsentVerifier.RequestVerificationAsync(reason);
        if (result == UserConsentVerificationResult.Canceled) throw new OperationCanceledException();
        return result == UserConsentVerificationResult.Verified;
    }

    internal static async Task<bool> IsAvailableAsync() =>
        await UserConsentVerifier.CheckAvailabilityAsync() == UserConsentVerifierAvailability.Available;
}
