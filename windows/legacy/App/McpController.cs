using System.Security.Cryptography;
using System.Windows;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.Mcp;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Routes one MCP review through the same selected signer and modal gate as the desktop.</summary>
internal sealed class McpController : IDisposable
{
    private readonly Window _owner;
    private readonly LegacySigningService _signing;
    private readonly AppPreferences _preferences;
    private readonly Func<LegacyCertificate?> _selectedReader;
    private readonly Func<bool> _usePhone, _beginReview;
    private readonly Func<LegacyPhoneSigner?> _phone;
    private readonly Action _endReview;
    private readonly Action<string> _notify;
    private readonly McpGrantStore _store = new();
    private readonly AppMcpService _service;
    private volatile bool _stopped = true;

    internal McpController(Window owner, LegacySigningService signing, AppPreferences preferences,
        Func<LegacyCertificate?> selectedReader, Func<bool> usePhone, Func<LegacyPhoneSigner?> phone,
        Func<bool> beginReview, Action endReview, Action<string> notify)
    {
        _owner = owner;
        _signing = signing;
        _preferences = preferences;
        _selectedReader = selectedReader;
        _usePhone = usePhone;
        _phone = phone;
        _beginReview = beginReview;
        _endReview = endReview;
        _notify = notify;
        _service = new AppMcpService(_store, () => _stopped,
            (job, pdf, token) => Task.Run(() => Run(job, [pdf], token) ?? throw new InvalidDataException()),
            signBatch: (job, pdfs, token) => Task.Run(() => { Run(job, pdfs, token); }));
    }

    internal void Start()
    {
        if (!_stopped) return;
        _stopped = false;
        _service.Start();
    }

    internal void ShowSettings()
    {
        if (!_stopped) McpSettingsPage.Show(_owner, _service);
    }

    internal void Stop()
    {
        _stopped = true;
        _service.Stop();
    }

    public void Dispose()
    {
        Stop();
        _store.Dispose();
    }

    private byte[]? Run(AppMcpJob job, IReadOnlyList<byte[]> pdfs, CancellationToken token)
    {
        if (_stopped || !job.Authorized || _owner.Dispatcher.HasShutdownStarted)
            throw new OperationCanceledException();
        if (_service.FolderPath is not string folder || pdfs.Count != job.Documents.Count) throw new InvalidDataException();
        for (var i = 0; i < pdfs.Count; i++)
        {
            token.ThrowIfCancellationRequested();
            using var hash = SHA256.Create();
            if (Hex.Encode(hash.ComputeHash(pdfs[i])) != job.Documents[i].Hash) throw new InvalidDataException();
        }
        LegacyCertificate? reader = null;
        LegacyPhoneSigner? phone = null;
        var active = false;
        var missingSigner = false;
        try
        {
            var options = _owner.Dispatcher.Invoke(() =>
            {
                if (_stopped || !job.Authorized || !_beginReview()) throw new OperationCanceledException();
                active = true;
                var remote = _usePhone();
                if (remote) phone = _phone();
                else reader = _selectedReader();
                var identity = phone?.Details ?? reader?.Details;
                if (identity == null || identity.IsExpired || identity.IsNotYetValid)
                {
                    missingSigner = true;
                    throw new InvalidOperationException();
                }
                var method = remote ? T("Telefon", "Phone", "Телефон") : reader!.Reader;
                var result = McpReview.Show(_owner, job, pdfs, folder, identity, method, _preferences, token);
                if (_stopped || result == null || !job.Authorized || remote != _usePhone() ||
                    (remote ? !phone!.IsSameSession(_phone()) : !ReferenceEquals(_selectedReader(), reader)))
                    throw new OperationCanceledException();
                return result;
            });
            token.ThrowIfCancellationRequested();
            var approved = new LegacyMcpSigning(_signing, job, pdfs, options);
            if (phone != null)
            {
                var result = _owner.Dispatcher.Invoke(() =>
                {
                    if (_stopped || !job.Authorized || !_usePhone() || !phone.IsSameSession(_phone()))
                        throw new OperationCanceledException();
                    return McpReview.WaitForPhone(_owner, job, approved, phone);
                });
                return result.GetAwaiter().GetResult();
            }
            return approved.SignReader(reader!, (cert, items) => _owner.Dispatcher.Invoke(() =>
            {
                if (_stopped || _usePhone() || !ReferenceEquals(_selectedReader(), reader)) return null;
                token.ThrowIfCancellationRequested();
                job.ThrowIfRevoked();
                return ApprovalWindow.Request(_owner, cert, items, folder, "MCP · " + job.Client.Name,
                    vault: _signing.PinVault, cancellation: token, trustScope: "mcp:" + job.Client.Id.ToString("N"));
            }));
        }
        catch (OperationCanceledException) { throw; }
        catch (CardException error) when (error.Kind == CardErrorKind.Cancelled)
        {
            throw new OperationCanceledException();
        }
        catch (PhoneSignerException error) when (error.Code is PhoneSignerFailureCode.Cancelled or PhoneSignerFailureCode.Declined)
        {
            throw new OperationCanceledException();
        }
        catch (Exception)
        {
            if (active && !_stopped && !_owner.Dispatcher.HasShutdownStarted)
                _owner.Dispatcher.Invoke(() => _notify(Get(missingSigner ? "automation_mcp_no_signer" : "Error_SignFailed")));
            throw;
        }
        finally
        {
            if (active && !_owner.Dispatcher.HasShutdownStarted)
                _owner.Dispatcher.Invoke(_endReview);
        }
    }
}
