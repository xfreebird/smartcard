using System.Runtime.InteropServices;
using MoldSign.Core;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // Pure ABI/golden-byte checks. This does not load a vendor library, enumerate
    // a radio, pair a phone, or require Bluetooth hardware in the guest.
    private static void CheckBroadcomAbi()
    {
        Require(Marshal.SizeOf(typeof(BroadcomGattValue)) == 602, "BTW attribute-value size");
        Require((int)Marshal.OffsetOf(typeof(BroadcomGattValue), nameof(BroadcomGattValue.Data)) == 2, "BTW attribute-value data offset");
        Require(Marshal.SizeOf(typeof(BroadcomRadioInfo)) == 520, "Bluetooth radio-info size");
        Require((int)Marshal.OffsetOf(typeof(BroadcomRadioInfo), nameof(BroadcomRadioInfo.Address)) == 8, "Bluetooth address alignment");
        Require((int)Marshal.OffsetOf(typeof(BroadcomRadioInfo), nameof(BroadcomRadioInfo.Manufacturer)) == 518, "Bluetooth manufacturer offset");
        var service = new Guid("C19EFC63-1BA4-46FF-BB2F-55999BBA8864");
        Require(BroadcomGattNative.NativeGuid(service) == new Guid("9BBA8864-5599-BB2F-FF46-A41B63FC9EC1"), "BTW native service UUID");
        Require(BroadcomGattNative.InstanceGuid(service) == new Guid("6488BA9B-9955-2FBB-FF46-A41B63FC9EC1"), "BTW service association UUID");
        Require(BitConverter.ToString(BroadcomGattNative.NativeGuid(service).ToByteArray()).Replace("-", "") == "6488BA9B99552FBBFF46A41B63FC9EC1", "BTW UUID memory bytes");
        foreach (var callback in new[] { typeof(BroadcomGattNative.ConnectCallback), typeof(BroadcomGattNative.CompleteCallback), typeof(BroadcomGattNative.RequestCallback) })
        {
            var attributes = callback.GetCustomAttributes(typeof(UnmanagedFunctionPointerAttribute), false);
            Require(attributes.Length == 1 && ((UnmanagedFunctionPointerAttribute)attributes[0]).CallingConvention == CallingConvention.Cdecl, "BTW callback calling convention");
        }
        Console.WriteLine("Broadcom ABI and UUID golden-byte checks passed (no hardware).");
    }
}
