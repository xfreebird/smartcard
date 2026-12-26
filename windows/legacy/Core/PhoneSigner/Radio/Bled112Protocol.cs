using System.Diagnostics;
using System.Security.Cryptography;

namespace MoldSign.Core;

// Silicon Labs Bluetooth LE Software API Reference Manual v1.10, sections
// 3.1, 4.1, 4.3 and 4.4. USB CDC uses regular BGAPI, without UART packet mode.
// Treat a failed ATT procedure as a link failure. A malformed BGAPI exchange
// invalidates the adapter session itself, so subsequent commands cannot be
// acknowledged by a stale response.
internal sealed class Bled112PeerException : Exception { }

internal sealed class Bled112Protocol(IBled112Port serial, CancellationToken stop)
{
    internal sealed class Peer(byte[] address, byte type)
    {
        internal byte[] Address { get; } = address;
        internal byte Type { get; } = type;
        internal string Identity { get; } = BackoffKey(address, type);

        private static string BackoffKey(byte[] address, byte type)
        {
            using var hash = SHA256.Create();
            return BitConverter.ToString(hash.ComputeHash(new byte[] { type }.Concat(address).ToArray()));
        }
    }

    private sealed class Message(bool isEvent, int code, byte[] payload)
    {
        internal bool Event { get; } = isEvent;
        internal int Code { get; } = code;
        internal byte[] Data { get; } = payload;
    }

    private sealed class ChangedException : Exception { }

    private const int ScanReport = 0x0600, Status = 0x0300, Disconnected = 0x0304;
    private const int Completed = 0x0401, Group = 0x0402, Information = 0x0404, Value = 0x0405;
    private const int ReadGroups = 0x0401, ReadByType = 0x0402, FindInformation = 0x0403, Write = 0x0405;
    private static readonly byte[] Service = WireUuid(PhoneGatt.Service);
    private static readonly byte[] ToPhone = WireUuid(PhoneGatt.ToPhone);
    private static readonly byte[] ToComputer = WireUuid(PhoneGatt.ToComputer);
    private readonly Stopwatch _time = Stopwatch.StartNew();
    private readonly byte[] _frame = new byte[64];
    private readonly Queue<Message> _events = new();
    private long _partialSince;
    private int _used;
    private bool _scanning, _connecting, _connected, _subscribed, _unsynchronized;
    private byte _connection;
    private int _write, _notify;

    private static byte[] WireUuid(Guid value)
    {
        var bytes = value.ToByteArray();
        // Guid has mixed byte order; Bluetooth sends the least significant octet first.
        Array.Reverse(bytes, 0, 4);
        Array.Reverse(bytes, 4, 2);
        Array.Reverse(bytes, 6, 2);
        Array.Reverse(bytes);
        return bytes;
    }

    private static int U16(byte[] data, int at) => data[at] | data[at + 1] << 8;
    private static byte Lo(int value) => (byte)(value & 255);
    private static byte Hi(int value) => (byte)(value >> 8);
    private static bool Match(byte[] data, int at, byte[] value) =>
        data.Length >= at + value.Length && data.AsSpan(at, value.Length).SequenceEqual(value);

    // A poll may return no bytes, half a header, or part of a body. Never
    // allocate from the 11-bit wire length before enforcing the device limit.
    private Message? Read()
    {
        if (_used > 0 && _time.ElapsedMilliseconds - _partialSince >= 1500)
            throw new InvalidOperationException();
        int needed = (_used < 4 ? 4 : 4 + _frame[1]) - _used;
        int count = serial.Read(_frame, _used, needed);
        if (count == 0) return null;
        if (count < 0 || count > needed) throw new InvalidOperationException();
        if (_used == 0) _partialSince = _time.ElapsedMilliseconds;
        _used += count;
        if (_used < 4) return null;
        if (_frame[0] is not (0 or 0x80) || _frame[1] > 60) throw new InvalidOperationException();
        if (_used < 4 + _frame[1]) return null;
        _used = 0;
        return new Message(_frame[0] == 0x80, _frame[2] << 8 | _frame[3], _frame.AsSpan(4, _frame[1]).ToArray());
    }

    private byte[] Command(int code, int expected, params byte[] arguments)
    {
        if (_unsynchronized || arguments.Length > 60) throw new InvalidOperationException();
        _unsynchronized = true;
        byte[] request = [0, (byte)arguments.Length, Hi(code), Lo(code), .. arguments];
        serial.Write(request);
        // Finish the command/response pair even if cancelled, then stop the
        // ongoing GAP procedure or disconnect just the reserved connection.
        long deadline = _time.ElapsedMilliseconds + 1500;
        while (_time.ElapsedMilliseconds < deadline)
        {
            var frame = Read();
            if (frame == null) continue;
            if (frame.Event)
            {
                if (_events.Count >= 128) throw new InvalidOperationException();
                _events.Enqueue(frame);
                continue;
            }
            if (frame.Code != code || frame.Data.Length != expected) throw new InvalidOperationException();
            _unsynchronized = false;
            return frame.Data;
        }
        throw new InvalidOperationException();
    }

    private Message? Event(bool cleanup = false)
    {
        if (!cleanup) stop.ThrowIfCancellationRequested();
        var frame = _events.Count != 0 ? _events.Dequeue() : Read();
        if (frame == null) return null;
        if (!frame.Event || frame.Code == 0x0000) throw new InvalidOperationException(); // reset
        if (frame.Code == Disconnected && frame.Data.Length == 3 && frame.Data[0] == _connection &&
            (_connected || _connecting))
        {
            _connecting = _connected = false;
            if (!cleanup) throw new Bled112PeerException();
        }
        return frame;
    }

    internal void Initialize()
    {
        stop.ThrowIfCancellationRequested();
        var info = Command(0x0008, 12); // system_get_info
        if (U16(info, 0) != 1) throw new InvalidOperationException();
        stop.ThrowIfCancellationRequested();
        if (U16(Command(0x0607, 2, 80, 0, 64, 0, 1), 0) != 0) throw new InvalidOperationException();
    }

    internal void Scan()
    {
        stop.ThrowIfCancellationRequested();
        if (_connected || _connecting || _scanning || U16(Command(0x0602, 2, 2), 0) != 0)
            throw new InvalidOperationException();
        _scanning = true;
    }

    internal static Peer? Advertisement(byte[] data)
    {
        if (data.Length < 11 || data[1] is not (0 or 4) || data[8] > 1 ||
            data[10] > 31 || data.Length != 11 + data[10]) return null;
        bool found = false;
        for (int next = 11; next < data.Length;)
        {
            int length = data[next++];
            if (length == 0)
            {
                if (data.Skip(next).Any(b => b != 0)) return null;
                break;
            }
            if (next + length > data.Length) return null;
            if (data[next] is 6 or 7) // incomplete/complete 128-bit service UUID list
            {
                if ((length - 1) % 16 != 0) return null;
                for (int pos = next + 1; pos < next + length; pos += 16)
                    if (Match(data, pos, Service)) found = true;
            }
            next += length;
        }
        // The app advertises no name. Its identity is established only by
        // the existing phone protocol, never by this ephemeral BLE address.
        return found ? new Peer(data.AsSpan(2, 6).ToArray(), data[8]) : null;
    }

    internal Peer Find(Func<string, bool> eligible)
    {
        if (!_scanning) throw new InvalidOperationException();
        while (true)
        {
            var frame = Event();
            if (frame?.Code == ScanReport && Advertisement(frame.Data) is { } peer && eligible(peer.Identity))
                return peer;
        }
    }

    internal void Connect(Peer target)
    {
        stop.ThrowIfCancellationRequested();
        if (!_scanning || target.Address.Length != 6 || target.Type > 1) throw new InvalidOperationException();
        EndProcedure();
        stop.ThrowIfCancellationRequested();
        // 30–50 ms interval, 4 s supervision timeout, no slave latency.
        var response = Command(0x0603, 3, [.. target.Address, target.Type, 24, 0, 40, 0, 144, 1, 0, 0]);
        if (U16(response, 0) != 0) throw new Bled112PeerException();
        _connecting = true;
        _connection = response[2];
        long deadline = _time.ElapsedMilliseconds + 10_000;
        while (_time.ElapsedMilliseconds < deadline)
        {
            var frame = Event();
            if (frame?.Code != Status || frame.Data.Length != 16 || frame.Data[0] != _connection) continue;
            var data = frame.Data;
            if ((data[1] & 5) != 5) continue;
            _connecting = false;
            _connected = true;
            if (!Match(data, 2, target.Address) || data[8] != target.Type) throw new Bled112PeerException();
            for (int attempt = 0; attempt < 2; attempt++)
            {
                try { Discover(); return; }
                catch (ChangedException) { /* Services changed before setup completed. Rediscover once. */ }
            }
            throw new Bled112PeerException();
        }
        throw new Bled112PeerException();
    }

    // A procedure can deliver zero or several matching records before completion.
    // Refuse duplicates immediately and require a result when the procedure ends.
    private sealed class RequiredAttribute<T> where T : struct
    {
        private T? _value;
        internal T Value => _value ?? throw new Bled112PeerException();
        internal void Accept(T value)
        {
            if (_value.HasValue) throw new Bled112PeerException();
            _value = value;
        }
    }

    private void Discover()
    {
        var range = new RequiredAttribute<(int First, int Last)>();
        _write = _notify = 0;
        // Primary services (0x2800). Only one exact vendor service is allowed.
        Procedure(ReadGroups, [_connection, 1, 0, 0xff, 0xff, 2, 0, 0x28], (code, data) =>
        {
            if (code != Group || data.Length < 6 || data.Length != 6 + data[5]) throw new Bled112PeerException();
            if (data[5] != 16 || !Match(data, 6, Service)) return;
            int start = U16(data, 1), end = U16(data, 3);
            if (start == 0 || start >= end) throw new Bled112PeerException();
            range.Accept((start, end));
        });
        var (first, last) = range.Value;

        // 0x2803 declarations carry the properties and the actual value handle.
        // Bound the CCCD lookup by the *next* declaration, even for unknown characteristics.
        int previous = first, descriptorEnd = last;
        Procedure(ReadByType, [_connection, Lo(first), Hi(first), Lo(last), Hi(last), 2, 3, 0x28], (code, data) =>
        {
            if (code != Value || data[3] != 3 || data[4] is not (5 or 19)) throw new Bled112PeerException();
            int declaration = U16(data, 1), handle = U16(data, 6);
            if (declaration <= previous || handle <= declaration || handle > last) throw new Bled112PeerException();
            previous = handle;
            if (_notify != 0) descriptorEnd = Math.Min(descriptorEnd, declaration - 1);
            if (data[4] != 19) return;
            if (Match(data, 8, ToPhone))
            {
                if (_write != 0 || (data[5] & 8) == 0) throw new Bled112PeerException();
                _write = handle;
            }
            else if (Match(data, 8, ToComputer))
            {
                if (_notify != 0 || (data[5] & 16) == 0) throw new Bled112PeerException();
                _notify = handle;
            }
        });
        if (_write == 0 || _notify == 0 || descriptorEnd <= _notify) throw new Bled112PeerException();

        var configuration = new RequiredAttribute<int>();
        Procedure(FindInformation, [_connection, Lo(_notify + 1), Hi(_notify + 1), Lo(descriptorEnd), Hi(descriptorEnd)],
            (code, data) =>
            {
                if (code != Information || data.Length < 4 || data.Length != 4 + data[3]) throw new Bled112PeerException();
                int handle = U16(data, 1);
                if (handle <= _notify || handle > descriptorEnd) throw new Bled112PeerException();
                if (data[3] != 2 || U16(data, 4) != 0x2902) return;
                configuration.Accept(handle);
            });
        int cccd = configuration.Value;
        Procedure(Write, [_connection, Lo(cccd), Hi(cccd), 2, 1, 0], null);
        _subscribed = true;
    }

    private void Procedure(int command, byte[] args, Action<int, byte[]>? report,
        Action<byte[]>? receive = null)
    {
        stop.ThrowIfCancellationRequested();
        var result = Command(command, 3, args);
        if (result[0] != _connection || U16(result, 1) != 0) throw new Bled112PeerException();
        long deadline = _time.ElapsedMilliseconds + 8000;
        bool changed = false;
        while (_time.ElapsedMilliseconds < deadline)
        {
            var frame = Event();
            if (frame == null || frame.Code >> 8 != 4) continue;
            var data = frame.Data;
            if (data.Length == 0 || data[0] != _connection) throw new Bled112PeerException();
            if (frame.Code == Completed)
            {
                if (data.Length != 5) throw new Bled112PeerException();
                if (changed) throw new ChangedException();
                if (U16(data, 1) != 0 ||
                    (command == Write && U16(data, 3) != 0 && U16(data, 3) != U16(args, 1)))
                    throw new Bled112PeerException();
                return;
            }
            if (frame.Code == Value)
            {
                if (data.Length < 5 || data.Length != 5 + data[4]) throw new Bled112PeerException();
                if (receive != null) { Notify(data, receive); continue; }
                if (data[3] is 2 or 5 && data[4] == 4)
                {
                    // A four-byte indication during discovery may invalidate the
                    // service table. Drain the old procedure before reading it again.
                    if (data[3] == 5 && U16(Command(0x0407, 2, _connection), 0) != 0)
                        throw new Bled112PeerException();
                    changed = true;
                    continue;
                }
            }
            if (changed) continue;
            if (report == null) throw new Bled112PeerException();
            report(frame.Code, data);
        }
        throw new Bled112PeerException();
    }

    // Attribute Write (0x05) has two distinct acknowledgements. The immediate
    // command result alone only says the adapter accepted the operation.
    internal void Send(byte[] value, Action<byte[]> receive)
    {
        if (!_connected || !_subscribed || value.Length is 0 or > 20) throw new Bled112PeerException();
        Procedure(Write, [_connection, Lo(_write), Hi(_write), (byte)value.Length, .. value], null, receive);
    }

    internal void Poll(Action<byte[]> receive)
    {
        if (!_connected || !_subscribed) throw new Bled112PeerException();
        var frame = Event();
        if (frame?.Code == Value) Notify(frame.Data, receive);
        else if (frame?.Code >> 8 == 4) throw new Bled112PeerException();
    }

    private void Notify(byte[] data, Action<byte[]> receive)
    {
        // Never concatenate another characteristic or a service-change indication
        // into the current encrypted record stream.
        if (data.Length < 5 || data[0] != _connection || U16(data, 1) != _notify ||
            data[3] != 1 || data[4] is 0 or > 20 || data.Length != 5 + data[4])
            throw new Bled112PeerException();
        receive(data.AsSpan(5).ToArray());
    }

    private void EndProcedure()
    {
        _scanning = false;
        var result = Command(0x0604, 2);
        if (_connecting)
        {
            // A connection could have completed while we cancelled the GAP procedure.
            _connecting = false;
            _connected = _events.Any(e => e.Code == Status && e.Data.Length == 16 &&
                e.Data[0] == _connection && (e.Data[1] & 1) != 0);
        }
        if (!_connected && U16(result, 0) != 0) throw new InvalidOperationException();
    }

    internal void Release()
    {
        try
        {
            if (_unsynchronized) return;
            if (_connecting || _scanning) EndProcedure();
            if (!_connected) return;
            var result = Command(0x0300, 3, _connection);
            if (result[0] != _connection) throw new InvalidOperationException();
            long deadline = _time.ElapsedMilliseconds + 1500;
            while (_connected && _time.ElapsedMilliseconds < deadline) Event(cleanup: true);
            if (_connected) throw new InvalidOperationException();
        }
        finally
        {
            _scanning = _connecting = _connected = _subscribed = false;
            _write = _notify = 0;
            _events.Clear();
        }
    }
}
