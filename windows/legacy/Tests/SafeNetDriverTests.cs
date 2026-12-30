namespace MoldSign.Core.Tests;

public sealed class SafeNetDriverTests
{
    private static bool Missing(string id, uint problem, bool client = false, bool read = false) =>
        SafeNetDriver.Missing([new(id, problem)], client, read);

    [Theory]
    [InlineData(@"USB\VID_08E6&PID_34D2&MI_01\6&1&0&0001", 28u, true)] // no driver for the reader part
    [InlineData(@"USB\VID_08E6&PID_34D2&MI_01\6&1&0&0001", 0u, false)] // works with the reader driver Windows has
    [InlineData(@"USB\VID_08E6&PID_34D2\D3A3", 28u, true)]
    [InlineData(@"USB\VID_08E6&PID_34D2&MI_00\6&1&0&0000", 28u, false)] // the FIDO key
    [InlineData(@"USB\VID_08E6&PID_34D2&MI_01\6&1&0&0001", 22u, false)] // the person disabled it
    [InlineData(@"USB\VID_08E6&PID_3437\5&1", 28u, false)] // another reader of the same maker
    [InlineData(@"USB\VID_096E&PID_0807\5&2", 28u, false)] // ePass2003
    public void Only_a_SafeNet_token_without_a_working_driver_counts(string id, uint problem, bool missing) =>
        Assert.Equal(missing, Missing(id, problem));

    [Fact]
    public void An_older_token_needs_the_client_unless_its_certificate_was_read()
    {
        const string token = @"USB\VID_0529&PID_0620\5&1";
        Assert.True(Missing(token, 0));
        Assert.False(Missing(token, 0, client: true));
        Assert.False(Missing(token, 0, read: true));
        Assert.True(Missing(token, 28, client: true));
    }

    [Fact]
    public void The_named_release_installs_on_that_Windows()
    {
        Assert.Equal("10.8-R6", SafeNetDriver.Release(new Version(6, 1, 7601)));
        Assert.Equal("10.8-R9", SafeNetDriver.Release(new Version(6, 3, 9600)));
        Assert.Null(SafeNetDriver.Release(new Version(10, 0)));
    }
}
