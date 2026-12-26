#if NETFRAMEWORK
using MoldSign.Core;
#endif
using System.Net;
using System.Net.Sockets;

namespace MoldSign.Desktop.Mcp;

/// <summary>Streamable HTTP for local programs, on 127.0.0.1 only. Each connection carries one message.</summary>
public sealed class AppMcpListener
{
    public const int DefaultPort = 18481;
    private const int MaxConnections = 16;
    private static readonly TimeSpan RequestTime = TimeSpan.FromSeconds(10), ConnectionTime = TimeSpan.FromMinutes(5);

    public delegate Task<AppMcpReply> Handler(string token, byte[] body, string? version, CancellationToken cancellation);

    private readonly Socket _socket;
    private readonly Handler _handler;
    private readonly Lock _stopGate = new();
    private readonly CancellationTokenSource _stopping;
    private Task? _cancellation;

    public int Port { get; }
    /// <summary>Completes once the listener, all handlers and their cancellation callbacks have stopped.</summary>
    public Task Completion { get; }

    /// <summary>
    /// Binds and starts to accept. Port 0 takes a free one (tests). Throws <see cref="SocketException"/> when another
    /// program has the port: it is held exclusively, so no other program can listen beside it either.
    /// </summary>
    public AppMcpListener(int port, Handler handler)
    {
        ArgumentNullException.ThrowIfNull(handler);
        _handler = handler;
        _socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        try
        {
            if (OperatingSystem.IsWindows()) _socket.ExclusiveAddressUse = true;
            _socket.Bind(new IPEndPoint(IPAddress.Loopback, port));
            _socket.Listen(MaxConnections);
        }
        catch { _socket.Dispose(); throw; }
        Port = ((IPEndPoint)_socket.LocalEndPoint!).Port;
        _stopping = new();
        // Even an immediate Stop must run the cleanup in AcceptAsync.
        Completion = Task.Run(AcceptAsync, CancellationToken.None);
    }

    /// <summary>Raised on a thread-pool thread if the listener fails later on. Not raised by <see cref="Stop"/>.</summary>
    public event Action? Failed;

    /// <summary>Releases the port and ends every connection. Handlers see their token cancelled.</summary>
    public void Stop() => BeginStop();

    private bool BeginStop()
    {
        lock (_stopGate)
        {
            if (_cancellation is not null) return false;
            _cancellation = _stopping.CancelAsync();
            _socket.Dispose();
            return true;
        }
    }

    private async Task AcceptAsync()
    {
        var connections = new List<Task>(MaxConnections);
        try
        {
            while (true)
            {
                Socket client;
                try { client = await _socket.AcceptAsync(_stopping.Token).ConfigureAwait(false); }
                // The caller hung up before it was accepted.
                catch (SocketException error) when (error.SocketErrorCode is SocketError.ConnectionReset or SocketError.ConnectionAborted) { continue; }
                if (!IsLoopback(client)) { client.Dispose(); continue; }
                connections.RemoveAll(task => task.IsCompleted);
                if (connections.Count >= MaxConnections)
                {
                    client.Dispose();
                    continue;
                }
                // ServeAsync owns the accepted socket even if Stop races with scheduling.
                connections.Add(Task.Run(() => ServeAsync(client), CancellationToken.None));
            }
        }
        catch (Exception error) when (error is SocketException or ObjectDisposedException or OperationCanceledException)
        {
            if (BeginStop()) Failed?.Invoke();
        }
        finally
        {
            Stop();
            connections.Add(_cancellation!);
            // Handler and callback failures must not escape shutdown or disclose request details.
#if NETFRAMEWORK
            await FrameworkMcp.IgnoreErrors(Task.WhenAll(connections)).ConfigureAwait(false);
#else
            await Task.WhenAll(connections).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
#endif
            _stopping.Dispose();
        }
    }

    private static bool IsLoopback(Socket client)
    {
        try { return client.RemoteEndPoint is IPEndPoint { Address: var address } && address.Equals(IPAddress.Loopback); }
        catch (SocketException) { return false; }
    }

    private async Task ServeAsync(Socket client)
    {
        using var life = CancellationTokenSource.CreateLinkedTokenSource(_stopping.Token);
        life.CancelAfter(ConnectionTime);
        try
        {
            AppMcpReply reply;
            try
            {
                var request = await ReceiveAsync(client, life.Token).ConfigureAwait(false);
                reply = await _handler(request.Bearer, request.Body, request.Version, life.Token).ConfigureAwait(false);
            }
            catch (AppMcpHttpException refusal) { reply = new(refusal.Status); }
            life.Token.ThrowIfCancellationRequested();
            ReadOnlyMemory<byte> bytes = AppMcpHttp.Response(reply);
            while (!bytes.IsEmpty) bytes = bytes[await client.SendAsync(bytes, SocketFlags.None, life.Token).ConfigureAwait(false)..];
            client.Shutdown(SocketShutdown.Send);
            // Closing with unread bytes resets the connection, and the client would lose the answer to a refused request.
            life.CancelAfter(TimeSpan.FromSeconds(1));
            var rest = new byte[8192];
            for (var total = 0; total < 128 * 1024;)
            {
                var count = await client.ReceiveAsync(rest, SocketFlags.None, life.Token).ConfigureAwait(false);
                if (count == 0) break;
                total += count;
            }
        }
        // Nothing about a failure is kept or sent: it could name a file or a device.
        catch (Exception) { }
        finally
        {
            // A connection ended by Stop is reset, so that the port can be taken again at once.
            if (_stopping.IsCancellationRequested) try { client.LingerState = new LingerOption(true, 0); } catch (Exception error) when (error is SocketException or ObjectDisposedException) { }
            client.Dispose();
        }
    }

    private async Task<AppMcpHttpRequest> ReceiveAsync(Socket client, CancellationToken cancellation)
    {
        // One deadline for the whole request, fragmented headers and body included.
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(RequestTime);
        var parser = new AppMcpHttp(Port);
        var chunk = new byte[8192];
        while (true)
        {
            var count = await client.ReceiveAsync(chunk, SocketFlags.None, deadline.Token).ConfigureAwait(false);
            if (count == 0) throw new AppMcpHttpException(400);
            if (parser.Append(chunk.AsSpan(0, count)) is { } request) return request;
        }
    }
}
