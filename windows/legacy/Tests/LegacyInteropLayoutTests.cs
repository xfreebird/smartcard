using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace MoldSign.Core.Tests;

public sealed class LegacyInteropLayoutTests
{
    [Theory]
    [InlineData(12)]
    [InlineData(68)]
    public void WinBio_copies_the_exact_SID_and_zero_pads_the_native_union(int length)
    {
        // Synthetic revision-1 SIDs at both accepted boundaries. No account or device lookup.
        var sid = Enumerable.Range(0, length).Select(i => (byte)(i + 1)).ToArray();
        sid[1] = (byte)((length - 8) / 4);
        var expected = new byte[76];
        expected[0] = 3;
        expected[4] = (byte)length;
        sid.CopyTo(expected, 8);
        var identity = WinBioIdentity.FromSid(sid);
        Array.Clear(sid);

        Assert.False(RuntimeHelpers.IsReferenceOrContainsReferences<WinBioIdentity>());
        Assert.Equal(expected.Length, Marshal.SizeOf<WinBioIdentity>());
        Assert.Equal(8, Marshal.OffsetOf<WinBioIdentity>(nameof(WinBioIdentity.Sid)).ToInt32());
        Assert.Equal(expected, MemoryMarshal.AsBytes(new[] { identity }.AsSpan()).ToArray());
        var address = Marshal.AllocHGlobal(expected.Length);
        try
        {
            Marshal.StructureToPtr(identity, address, false);
            var actual = new byte[expected.Length];
            Marshal.Copy(address, actual, 0, actual.Length);
            Assert.Equal(expected, actual);
        }
        finally { Marshal.FreeHGlobal(address); }
    }
}
