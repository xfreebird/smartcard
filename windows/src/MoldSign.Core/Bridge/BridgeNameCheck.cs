using System.Net;
using System.Net.Sockets;

namespace MoldSign.Core;

/// <summary>What a browser on this computer gets when it looks up the bridge's name.</summary>
public enum BridgeNameStatus
{
    /// <summary>The name leads to this computer: browsers reach the bridge.</summary>
    Reachable,
    /// <summary>The network answers other names but not this one, or answers it with another computer's address.</summary>
    Blocked,
    /// <summary>No name resolves now (offline): nothing can be said about this network.</summary>
    Unknown,
}

/// <summary>
/// Tells whether a browser on this computer can find the bridge by its name. Portals call the bridge as
/// <c>https://localhost.cts.md:18443</c>; public DNS answers that name with 127.0.0.1, but a router with DNS
/// rebind protection (FRITZ!Box by default) drops answers that point to the computer itself. The bridge then
/// runs and a site opened in Edge, Chrome or Firefox still lists no card. The Swift core has the same check
/// (<c>BridgeNameCheck.swift</c>).
/// </summary>
public static class BridgeNameCheck
{
    /// <summary>A name every network that reaches the portals answers: tells "this name is dropped" from "offline".</summary>
    public const string ControlHostName = "msign.gov.md";

    /// <summary>The line that makes the name resolve without the network, for the system's hosts file.</summary>
    public const string HostsLine = "127.0.0.1 " + BridgeProtocol.HostName;

    /// <summary>Addresses of a name, or null when the lookup fails.</summary>
    public delegate Task<IPAddress[]?> Resolver(string name, CancellationToken cancellation);

    /// <summary>Asks the system resolver (with its hosts file), as browsers without their own DNS see it.</summary>
    public static async Task<BridgeNameStatus> RunAsync(Resolver? resolver = null, CancellationToken cancellation = default)
    {
        resolver ??= SystemResolver;
        var bridge = await resolver(BridgeProtocol.HostName, cancellation).ConfigureAwait(false);
        if (bridge is { Length: > 0 }) return Evaluate(bridge, null);
        return Evaluate(bridge, await resolver(ControlHostName, cancellation).ConfigureAwait(false));
    }

    /// <summary><paramref name="control"/> counts only when the bridge's name has no answer.</summary>
    public static BridgeNameStatus Evaluate(IPAddress[]? bridge, IPAddress[]? control)
    {
        if (bridge is { Length: > 0 })
            return bridge.All(IsLoopback) ? BridgeNameStatus.Reachable : BridgeNameStatus.Blocked;
        return control is { Length: > 0 } ? BridgeNameStatus.Blocked : BridgeNameStatus.Unknown;
    }

    /// <summary>127.0.0.0/8, ::1 and the IPv4-mapped form of the former.</summary>
    public static bool IsLoopback(IPAddress address) =>
        IPAddress.IsLoopback(address.IsIPv4MappedToIPv6 ? address.MapToIPv4() : address);

    private static async Task<IPAddress[]?> SystemResolver(string name, CancellationToken cancellation)
    {
        try { return await Dns.GetHostAddressesAsync(name, cancellation).ConfigureAwait(false); }
        catch (SocketException) { return null; }
        catch (ArgumentException) { return null; }
    }
}
