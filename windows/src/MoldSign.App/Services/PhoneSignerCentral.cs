using System.Globalization;
using System.Runtime.InteropServices.WindowsRuntime;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Devices.Radios;

namespace MoldSign.App.Services;

/// <summary>
/// Computer side of the Bluetooth LE profile (spec/phone-signer.md §4) on Windows: watches for phones that
/// advertise the phone-signer service, connects to one at a time and hands it over as a record link. The phone
/// is the peripheral; Windows Bluetooth pairing is not used, the records are already authenticated and
/// encrypted above this layer. Nothing scans or connects outside <see cref="Start"/>…<see cref="Stop"/>.
/// </summary>
internal sealed class PhoneSignerCentral : IPhoneSignerCentral
{
    /// <summary>One fixed service for every phone: nothing in an advertisement names a particular phone.</summary>
    private static readonly Guid s_service = new("C19EFC63-1BA4-46FF-BB2F-55999BBA8864");
    /// <summary>Computer → phone, write with response.</summary>
    private static readonly Guid s_toPhone = new("1CD9562E-5253-4A96-9CE7-3913EEC4552F");
    /// <summary>Phone → computer, notifications.</summary>
    private static readonly Guid s_toComputer = new("008CA4F3-59A5-403D-9C3F-425C69157B08");
    private static readonly TimeSpan s_connectTimeout = TimeSpan.FromSeconds(10);

    private sealed class Connection(ulong address)
    {
        public ulong Address { get; } = address;
        public readonly SemaphoreSlim Writes = new(1, 1);
        public BluetoothLEDevice? Device;
        public GattSession? Session;
        public GattDeviceService? Service;
        public GattCharacteristic? ToPhone;
        /// <summary>
        /// Held for as long as the link lives. Windows delivers notifications only while the object that subscribed
        /// to them exists: left to a local variable it is collected some time after set-up, and the phone's answers
        /// stop arriving without any error (the pairing works, a signature asked for a minute later never comes).
        /// </summary>
        public GattCharacteristic? ToComputer;
        public PhoneSignerRecordLink? Link;
        public volatile bool Dropped;
    }

    private readonly Lock _lock = new();
    private readonly Dictionary<ulong, DateTimeOffset> _ignoredUntil = [];
    private BluetoothLEAdvertisementWatcher? _watcher;
    private Radio? _radio;
    private Connection? _connection;
    private bool _wanted;

    public event Action<PhoneSignerAvailability>? AvailabilityChanged;
    public event Action<IPhoneSignerLink, string>? Connected;

    public void Start()
    {
        lock (_lock) _wanted = true;
        _ = ScanAsync();
    }

    public void Stop()
    {
        Connection? current;
        lock (_lock)
        {
            _wanted = false;
            StopWatcher();
            current = _connection;
        }
        if (current is not null) Drop(current);
    }

    public void Ignore(string phone, TimeSpan duration)
    {
        if (!ulong.TryParse(phone, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var address)) return;
        lock (_lock) _ignoredUntil[address] = DateTimeOffset.UtcNow + duration;
    }

    public void ResetBackoff()
    {
        lock (_lock) _ignoredUntil.Clear();
    }

    // MARK: Scanning

    private async Task ScanAsync()
    {
        try
        {
            Radio? radio;
            lock (_lock) radio = _radio;
            if (radio is null)
            {
                var adapter = await BluetoothAdapter.GetDefaultAsync();
                if (adapter is null || !adapter.IsLowEnergySupported || !adapter.IsCentralRoleSupported
                    || await adapter.GetRadioAsync() is not { } found)
                {
                    AvailabilityChanged?.Invoke(PhoneSignerAvailability.Unsupported);
                    return;
                }
                lock (_lock)
                {
                    if (_radio is null)
                    {
                        _radio = found;
                        found.StateChanged += OnRadioChanged;
                    }
                    radio = _radio;
                }
            }
            if (radio.State != RadioState.On)
            {
                AvailabilityChanged?.Invoke(PhoneSignerAvailability.PoweredOff);
                lock (_lock) StopWatcher();
                return;
            }
            AvailabilityChanged?.Invoke(PhoneSignerAvailability.Ready);
            lock (_lock)
            {
                if (!_wanted || _connection is not null || _watcher is not null) return;
                // Active: phones may carry the 128-bit service identifier in the scan response.
                var watcher = new BluetoothLEAdvertisementWatcher { ScanningMode = BluetoothLEScanningMode.Active };
                watcher.AdvertisementFilter.Advertisement.ServiceUuids.Add(s_service);
                watcher.Received += OnReceived;
                watcher.Stopped += OnStopped;
                _watcher = watcher;
                watcher.Start();
            }
        }
        catch (Exception e)
        {
            AppLog.Error(e);
            AvailabilityChanged?.Invoke(PhoneSignerAvailability.Unsupported);
        }
    }

    /// <summary>Call with <see cref="_lock"/> held.</summary>
    private void StopWatcher()
    {
        if (_watcher is not { } watcher) return;
        _watcher = null;
        watcher.Received -= OnReceived;
        watcher.Stopped -= OnStopped;
        try
        {
            watcher.Stop();
        }
        catch (Exception)
        {
            // Already stopped by the system (radio off).
        }
    }

    private void OnRadioChanged(Radio radio, object args)
    {
        Connection? current = null;
        bool wanted;
        lock (_lock)
        {
            wanted = _wanted;
            if (radio.State != RadioState.On) current = _connection;
        }
        if (current is not null) Drop(current);
        if (wanted) _ = ScanAsync();
    }

    private void OnStopped(BluetoothLEAdvertisementWatcher watcher, BluetoothLEAdvertisementWatcherStoppedEventArgs args)
    {
        lock (_lock)
        {
            if (!ReferenceEquals(_watcher, watcher)) return;
            _watcher = null;
        }
        var availability = args.Error switch
        {
            BluetoothError.Success => (PhoneSignerAvailability?)null,
            BluetoothError.RadioNotAvailable => PhoneSignerAvailability.PoweredOff,
            BluetoothError.DisabledByUser or BluetoothError.DisabledByPolicy or BluetoothError.ConsentRequired =>
                PhoneSignerAvailability.Unauthorized,
            _ => PhoneSignerAvailability.Unsupported,
        };
        if (availability is { } value) AvailabilityChanged?.Invoke(value);
    }

    private void OnReceived(BluetoothLEAdvertisementWatcher watcher, BluetoothLEAdvertisementReceivedEventArgs args)
    {
        Connection candidate;
        lock (_lock)
        {
            if (!_wanted || _connection is not null || !ReferenceEquals(_watcher, watcher)) return;
            // Every advertisement arrives here, so a phone ignored a moment ago is seen again when its time is up.
            if (_ignoredUntil.TryGetValue(args.BluetoothAddress, out var until))
            {
                if (until > DateTimeOffset.UtcNow) return;
                _ignoredUntil.Remove(args.BluetoothAddress);
            }
            candidate = _connection = new Connection(args.BluetoothAddress);
            StopWatcher();
        }
        // Windows before 2004 does not say which kind of address this is; the address alone is used there.
        BluetoothAddressType? type = OperatingSystem.IsWindowsVersionAtLeast(10, 0, 19041) ? args.BluetoothAddressType : null;
        _ = ConnectAsync(candidate, type);
    }

    // MARK: Connecting

    private async Task ConnectAsync(Connection candidate, BluetoothAddressType? type)
    {
        var ready = false;
        try
        {
            var setup = SetUpAsync(candidate, type);
            if (await Task.WhenAny(setup, Task.Delay(s_connectTimeout)) == setup)
            {
                ready = await setup;
            }
            else
            {
                // A phone that went out of range between advertisement and connection must not block the others.
                _ = setup.ContinueWith(late => _ = late.Exception, TaskContinuationOptions.OnlyOnFaulted);
                lock (_lock)
                {
                    if (ReferenceEquals(_connection, candidate))
                        _ignoredUntil[candidate.Address] = DateTimeOffset.UtcNow + TimeSpan.FromSeconds(5);
                }
            }
        }
        catch (Exception)
        {
            // Out of range, radio switched off, a device that is not what its advertisement said.
        }
        if (!ready || candidate.Link is not { } link)
        {
            Drop(candidate);
            return;
        }
        lock (_lock)
        {
            if (!_wanted || !ReferenceEquals(_connection, candidate)) return;
            Connected?.Invoke(link, candidate.Address.ToString("X", CultureInfo.InvariantCulture));
        }
    }

    private async Task<bool> SetUpAsync(Connection candidate, BluetoothAddressType? type)
    {
        var device = type is { } known
            ? await BluetoothLEDevice.FromBluetoothAddressAsync(candidate.Address, known)
            : await BluetoothLEDevice.FromBluetoothAddressAsync(candidate.Address);
        if (device is null) return false;
        candidate.Device = device;
        if (candidate.Dropped)
        {
            device.Dispose();
            return false;
        }
        device.ConnectionStatusChanged += (changed, _) =>
        {
            if (changed.ConnectionStatus == BluetoothConnectionStatus.Disconnected) Drop(candidate);
        };
        var session = candidate.Session = await GattSession.FromDeviceIdAsync(device.BluetoothDeviceId);
        session.MaintainConnection = true;
        // Uncached: what Windows remembers about a phone's services from an earlier run may be stale.
        var services = await device.GetGattServicesForUuidAsync(s_service, BluetoothCacheMode.Uncached);
        if (services.Status != GattCommunicationStatus.Success || services.Services.Count == 0) return false;
        var service = candidate.Service = services.Services[0];
        var characteristics = await service.GetCharacteristicsAsync(BluetoothCacheMode.Uncached);
        if (characteristics.Status != GattCommunicationStatus.Success) return false;
        var toPhone = characteristics.Characteristics.FirstOrDefault(found => found.Uuid == s_toPhone);
        var toComputer = characteristics.Characteristics.FirstOrDefault(found => found.Uuid == s_toComputer);
        if (toPhone is null || toComputer is null) return false;
        candidate.ToPhone = toPhone;
        candidate.ToComputer = toComputer;
        var link = new PhoneSignerRecordLink(framed => WriteAsync(candidate, framed), () => Drop(candidate));
        candidate.Link = link;
        toComputer.ValueChanged += (_, changed) => link.Received(changed.CharacteristicValue.ToArray());
        var subscribed = await toComputer.WriteClientCharacteristicConfigurationDescriptorAsync(
            GattClientCharacteristicConfigurationDescriptorValue.Notify);
        return subscribed == GattCommunicationStatus.Success && !candidate.Dropped;
    }

    /// <summary>One framed record, one ATT write per piece, each acknowledged by the phone before the next.</summary>
    private async Task WriteAsync(Connection connection, byte[] framed)
    {
        await connection.Writes.WaitAsync();
        try
        {
            // The larger limit of a write with response would use long writes; stay within one packet.
            var size = Math.Max(20, (connection.Session?.MaxPduSize ?? 23) - 3);
            foreach (var piece in PhoneSignerRecordStream.Pieces(framed, size))
            {
                if (connection.Dropped || connection.ToPhone is not { } target) throw new PhoneSignerLinkException();
                var result = await target.WriteValueWithResultAsync(piece.AsBuffer(), GattWriteOption.WriteWithResponse);
                if (result.Status != GattCommunicationStatus.Success) throw new PhoneSignerLinkException();
            }
        }
        catch (Exception)
        {
            Drop(connection);
            throw new PhoneSignerLinkException();
        }
        finally
        {
            connection.Writes.Release();
        }
    }

    private void Drop(Connection connection)
    {
        bool wanted;
        lock (_lock)
        {
            if (connection.Dropped) return;
            connection.Dropped = true;
            if (ReferenceEquals(_connection, connection)) _connection = null;
            wanted = _wanted;
        }
        connection.Link?.Close();
        connection.ToPhone = null;
        connection.ToComputer = null;
        try
        {
            // Releasing every reference is what ends the Bluetooth connection on Windows.
            connection.Service?.Dispose();
            connection.Session?.Dispose();
            connection.Device?.Dispose();
        }
        catch (Exception e)
        {
            AppLog.Error(e);
        }
        if (wanted) _ = ScanAsync();
    }
}
