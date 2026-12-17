using System.Net;

namespace MoldSign.Core.Tests;

/// <summary>The check that tells "this network drops the bridge's name" from "works" and from "offline".</summary>
public sealed class BridgeNameCheckTests
{
    private static IPAddress[] Addresses(params string[] values) => values.Select(IPAddress.Parse).ToArray();

    [Fact]
    public void ANameThatLeadsHereIsReachable()
    {
        Assert.Equal(BridgeNameStatus.Reachable, BridgeNameCheck.Evaluate(Addresses("127.0.0.1"), null));
        Assert.Equal(BridgeNameStatus.Reachable, BridgeNameCheck.Evaluate(Addresses("127.0.0.1", "::1"), null));
    }

    [Fact]
    public void ANameTheNetworkDropsIsBlockedOnlyWhenOtherNamesResolve()
    {
        Assert.Equal(BridgeNameStatus.Blocked, BridgeNameCheck.Evaluate(null, Addresses("185.108.181.18")));
        Assert.Equal(BridgeNameStatus.Blocked, BridgeNameCheck.Evaluate([], Addresses("185.108.181.18")));
        Assert.Equal(BridgeNameStatus.Unknown, BridgeNameCheck.Evaluate(null, null));
        Assert.Equal(BridgeNameStatus.Unknown, BridgeNameCheck.Evaluate(null, []));
    }

    [Fact]
    public void ANameAnsweredWithAnotherComputerIsBlocked()
    {
        Assert.Equal(BridgeNameStatus.Blocked, BridgeNameCheck.Evaluate(Addresses("192.168.178.1"), null));
        Assert.Equal(BridgeNameStatus.Blocked, BridgeNameCheck.Evaluate(Addresses("127.0.0.1", "10.0.0.7"), null));
    }

    [Theory]
    [InlineData("127.0.0.1", true)]
    [InlineData("127.8.9.10", true)]
    [InlineData("::1", true)]
    [InlineData("::ffff:127.0.0.1", true)]
    [InlineData("192.168.178.1", false)]
    [InlineData("0.0.0.0", false)]
    [InlineData("128.0.0.1", false)]
    [InlineData("::", false)]
    [InlineData("fe80::1", false)]
    [InlineData("::ffff:10.0.0.1", false)]
    public void LoopbackAddresses(string address, bool expected) =>
        Assert.Equal(expected, BridgeNameCheck.IsLoopback(IPAddress.Parse(address)));

    [Fact]
    public async Task TheRunAsksForTheBridgeNameThenTheControl()
    {
        var asked = new List<string>();
        BridgeNameCheck.Resolver dropped = (name, _) =>
        {
            asked.Add(name);
            return Task.FromResult(name == BridgeNameCheck.ControlHostName ? Addresses("185.108.181.18") : null);
        };
        Assert.Equal(BridgeNameStatus.Blocked, await BridgeNameCheck.RunAsync(dropped));
        Assert.Equal([BridgeProtocol.HostName, BridgeNameCheck.ControlHostName], asked);

        asked.Clear();
        BridgeNameCheck.Resolver answered = (name, _) => { asked.Add(name); return Task.FromResult<IPAddress[]?>(Addresses("127.0.0.1")); };
        Assert.Equal(BridgeNameStatus.Reachable, await BridgeNameCheck.RunAsync(answered));
        Assert.Equal([BridgeProtocol.HostName], asked);

        Assert.Equal(BridgeNameStatus.Unknown, await BridgeNameCheck.RunAsync((_, _) => Task.FromResult<IPAddress[]?>(null)));
        Assert.Equal("127.0.0.1 localhost.cts.md", BridgeNameCheck.HostsLine);
    }

    [Fact]
    public async Task TheSystemResolverReadsThisComputersOwnName() =>
        Assert.NotEqual(BridgeNameStatus.Blocked, BridgeNameCheck.Evaluate(await Dns.GetHostAddressesAsync("localhost"), null));
}
