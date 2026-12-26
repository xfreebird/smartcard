using MoldSign.Core;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // Explicit isolated-guest check only: this requires no vendor BLE pack or
    // physical adapter in the guest. It never installs or replaces a stack.
    private static int CheckBluetoothWithoutVendor()
    {
        try
        {
            CheckBroadcomAbi();
            var central = LegacyPhoneRadio.Create(LegacyPhoneAdapter.Broadcom);
            using var reported = new ManualResetEventSlim();
            var status = PhoneSignerAvailability.Ready;
            int connected = 0;
            central.Connected += (_, _) => Interlocked.Increment(ref connected);
            central.AvailabilityChanged += value =>
            {
                status = value;
                reported.Set();
            };
            try
            {
                central.Start();
                Require(reported.Wait(TimeSpan.FromSeconds(15)), "selected vendor availability");
                Require(status == PhoneSignerAvailability.Unsupported, "missing vendor stops connection");
                Require(Volatile.Read(ref connected) == 0, "no connection or fallback");
            }
            finally { central.Stop(); }
            Console.WriteLine("Broadcom ABI and missing vendor stop checks passed.");
            return 0;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine($"Bluetooth availability check failed ({error.GetType().Name}).");
            return 1;
        }
    }
}
