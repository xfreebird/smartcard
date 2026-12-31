using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;
using MoldSign.Core;
using MoldSign.Core.Protection;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Local file protection, independent of document signing, saved cards and signing consent.</summary>
internal static class FileProtectionWindow
{
    internal static void Show(Window owner, string path, LegacySigningService service, Func<LegacyCertificate?> selected,
        Func<bool, string?>? pickPath = null, Func<string, string, string?>? savePath = null,
        Func<LegacyCertificate, CertificateRecipientPolicy, IReadOnlyList<CardEncryptionIdentity>>? readPublicKeys = null)
    {
        var dialog = new Dialog(owner, service, selected, pickPath, savePath, readPublicKeys ?? service.EncryptionIdentities);
        try { dialog.Open(path); }
        finally { dialog.Clear(); }
    }

    private sealed class Dialog : Window
    {
        private readonly LegacySigningService _service;
        private readonly Func<LegacyCertificate?> _selected;
        // Discovery returns public metadata only. Decryption always rechecks the live key through the service.
        private readonly Func<LegacyCertificate, CertificateRecipientPolicy, IReadOnlyList<CardEncryptionIdentity>> _readPublicKeys;
        private readonly Func<bool, string?>? _pickPath;
        private readonly Func<string, string, string?>? _savePath;
        private readonly StackPanel _form = new();
        private readonly ComboBox _operation = Ui.Selector(Get("protect_operation"));
        private readonly ComboBox _method = Ui.Selector(Get("protect_method"));
        private readonly ComboBox _keySize = Ui.Selector(Get("protect_key_size"));
        private readonly ComboBox _keys = Ui.Selector(Get("protect_recipient"));
        private readonly PasswordBox _password = Secret("protect_password", "ProtectionPassword");
        private readonly PasswordBox _confirm = Secret("protect_confirm_password", "ProtectionConfirm");
        private readonly PasswordBox _pin = Secret("protect_card_pin", "DecryptionPin");
        private readonly CheckBox _compatibility = new()
        {
            Content = Ui.Text(Get("protect_card_public_key")), Foreground = Ui.Ink, IsChecked = false
        };
        private readonly TextBlock _file = Ui.Text("", 13);
        private readonly TextBlock _recipient = Ui.Text("", 13);
        private readonly TextBlock _guide = Ui.Text("", 13, Ui.Muted);
        private readonly TextBlock _notice = Ui.Text("", 13);
        private readonly TextBlock _cardHint = Ui.Text("", 13, Ui.Muted);
        private readonly StackPanel _passFields, _certFields, _confirmField, _keyField, _pinField;
        private readonly Button _run, _cancel, _read, _load, _export;
        private LegacyCertificate? _card;
        private X509Certificate2? _certificate;
        private CardEncryptionIdentity? _identity;
        private string _source = "";
        private byte[]? _output;
        private bool _busy, _finished, _operationChosen;
        private bool Decrypt => _operation.SelectedIndex == 1;
        private bool Recipient => _method.SelectedIndex == 1;
        private CertificateRecipientPolicy Policy => _compatibility.IsChecked == true
            ? CertificateRecipientPolicy.CardPublicKey : CertificateRecipientPolicy.EncryptionCertificate;

        internal Dialog(Window owner, LegacySigningService service, Func<LegacyCertificate?> selected,
            Func<bool, string?>? pickPath, Func<string, string, string?>? savePath,
            Func<LegacyCertificate, CertificateRecipientPolicy, IReadOnlyList<CardEncryptionIdentity>> readPublicKeys)
        {
            _service = service;
            _readPublicKeys = readPublicKeys;
            _selected = selected;
            _pickPath = pickPath;
            _savePath = savePath;
            Title = "eSemnBun · " + Get("protect_title");
            Owner = owner;
            Icon = owner.Icon;
            ShowInTaskbar = false;
            WindowStartupLocation = WindowStartupLocation.CenterOwner;
            SizeToContent = SizeToContent.Height;
            Width = Math.Min(600, SystemParameters.WorkArea.Width);
            MaxHeight = SystemParameters.WorkArea.Height;
            ResizeMode = ResizeMode.NoResize;
            FontFamily = new FontFamily("Segoe UI");
            FontSize = 14;
            UseLayoutRounding = true;
            Background = Ui.Canvas;
            Foreground = Ui.Ink;
            AutomationProperties.SetAutomationId(this, "FileProtectionWindow");

            _operation.ItemsSource = new[] { Get("protect_encrypt"), Get("protect_decrypt") };
            _method.ItemsSource = new[] { Get("protect_password"), Get("protect_rsa_recipient") };
            _keySize.ItemsSource = new[] { "AES-128", "AES-192", "AES-256" };
            _operation.SelectedIndex = _method.SelectedIndex = 0;
            _keySize.SelectedIndex = 2;
            AutomationProperties.SetAutomationId(_operation, "ProtectionOperation");
            AutomationProperties.SetAutomationId(_method, "ProtectionMethod");
            AutomationProperties.SetAutomationId(_keySize, "ProtectionKeySize");
            AutomationProperties.SetAutomationId(_keys, "ProtectionIdentity");
            AutomationProperties.SetAutomationId(_compatibility, "ProtectionCardPublicKey");
            var choose = ButtonFor("protect_choose_file", "ProtectionChooseFile", async () => await ChooseSource());
            Add(Ui.Row(Ui.Text(Get("protect_title"), 22, bold: true), _operation));
            Add(Ui.Card(Ui.Row(_file, choose)));
            Add(Field(Get("protect_method"), _method));
            Add(_guide);

            _keyField = Field(Get("protect_key_size"), _keySize);
            _confirmField = Field(Get("protect_confirm_password"), _confirm);
            _passFields = Ui.Stack(_keyField, Field(Get("protect_password"), _password), _confirmField);
            Add(_passFields);
            _load = ButtonFor("protect_choose_certificate", "ProtectionLoadCertificate", async () => await Import());
            _read = ButtonFor("protect_read_card", "ProtectionReadCard", async () => await ReadCard());
            _export = ButtonFor("protect_export_certificate", "ProtectionExport", async () => await Export());
            _load.Margin = new Thickness(0, 0, 8, 4);
            _read.Margin = new Thickness(0, 0, 0, 4);
            DataObject.AddPastingHandler(_pin, (_, e) => e.CancelCommand());
            _pinField = Field(T("PIN pentru decriptarea acestui fișier", "PIN to decrypt this file",
                "PIN-код для расшифровки этого файла"), _pin);
            _pinField.Children.Add(Ui.Text(T("Introdu PIN-ul numeric al cheii de decriptare de pe eID.",
                "Enter the numeric PIN for the eID decryption key.",
                "Введите цифровой PIN-код ключа расшифровки на eID."), 12, Ui.Muted));
            _certFields = Ui.Stack(_compatibility, _cardHint, new WrapPanel { Children = { _load, _read } },
                _keys, _recipient, _export, _pinField);
            Add(_certFields);
            Add(Ui.Text(Get("protect_original"), 13, Ui.Muted));
            Add(Ui.Text(T(
                "Formatul CBC nu autentifică datele. Unele modificări sau parole greșite pot trece nedetectate. Verifică fișierul decriptat înainte de utilizare.",
                "CBC does not authenticate the data. Some changes or wrong passwords can go undetected. Check the decrypted file before use.",
                "Формат CBC не подтверждает целостность данных. Некоторые изменения или неверные пароли могут остаться незамеченными. Проверьте файл перед использованием."), 13, Ui.Warning));

            _cancel = ButtonFor("Action_Cancel", "ProtectionCancel", Close);
            _cancel.IsCancel = true;
            _run = ButtonFor("protect_encrypt", "ProtectionSubmit", async () => await Submit(), true);
            AutomationProperties.SetAutomationId(_notice, "ProtectionStatus");
            var footer = new StackPanel { Margin = new Thickness(0, 12, 0, 0) };
            _notice.Margin = new Thickness(0, 0, 0, 12);
            _notice.MaxHeight = 90;
            _notice.TextTrimming = TextTrimming.CharacterEllipsis;
            footer.Children.Add(_notice);
            footer.Children.Add(Ui.Row(_cancel, _run));
            var body = new DockPanel { Margin = new Thickness(24, 18, 24, 20) };
            DockPanel.SetDock(footer, Dock.Bottom);
            body.Children.Add(footer);
            body.Children.Add(new ScrollViewer
            {
                Content = _form, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, HorizontalContentAlignment = HorizontalAlignment.Stretch
            });
            Content = body;
            _operation.SelectionChanged += async (_, _) =>
            {
                if (_busy) return;
                _operationChosen = true;
                await ResetMethod();
            };
            _method.SelectionChanged += (_, _) =>
            {
                if (_busy) return;
                _compatibility.IsChecked = false;
                ResetRecipient();
            };
            _compatibility.Click += (_, _) => ResetRecipient();
            _keys.SelectionChanged += (_, _) => SelectIdentity();
            foreach (var box in new[] { _password, _confirm, _pin })
                box.PasswordChanged += (_, _) => { if (!_busy) { Notice(""); Refresh(); } };
            Closing += (_, e) => { if (_busy) e.Cancel = true; };
        }

        internal void Open(string path)
        {
            Refresh();
            if (!string.IsNullOrWhiteSpace(path)) Loaded += async (_, _) => await SetSource(path);
            ShowDialog();
        }

        private static Button ButtonFor(string key, string id, Action click, bool primary = false)
        {
            var button = Ui.Button(Get(key), click, primary);
            AutomationProperties.SetAutomationId(button, id);
            return button;
        }

        private static PasswordBox Secret(string key, string id)
        {
            var box = new PasswordBox
            {
                Background = Ui.Surface, Foreground = Ui.Ink, BorderBrush = Ui.Outline, CaretBrush = Ui.Ink,
                Padding = new Thickness(10, 6, 10, 6), MinHeight = 36, MaxLength = 0,
                VerticalContentAlignment = VerticalAlignment.Center, AllowDrop = false
            };
            AutomationProperties.SetName(box, Get(key));
            AutomationProperties.SetAutomationId(box, id);
            return box;
        }

        private static bool HasText(PasswordBox box)
        {
            using var value = box.SecurePassword;
            return value.Length != 0;
        }

        private static StackPanel Field(string label, Control control)
        {
            var title = Ui.Text(label, 14, bold: true);
            title.Margin = new Thickness(0, 0, 0, 6);
            return new StackPanel { Children = { title, control } };
        }

        private void Add(FrameworkElement child)
        {
            if (_form.Children.Count != 0) child.Margin = new Thickness(0, 12, 0, 0);
            _form.Children.Add(child);
        }

        private static string Display(string text) => string.Concat(text.Select(c =>
            char.IsControl(c) || char.GetUnicodeCategory(c) is UnicodeCategory.Format or UnicodeCategory.LineSeparator
                or UnicodeCategory.ParagraphSeparator ? $"\\u{(int)c:X4}" : c.ToString()));

        private static Visibility Visible(bool value) => value ? Visibility.Visible : Visibility.Collapsed;

        private void Refresh()
        {
            var decrypt = Decrypt;
            var recipient = Recipient;
            var selected = recipient ? _selected() : null;
            var canRead = selected is { Family: null };
            _file.Text = _source.Length == 0 ? Get("protect_file_step") : Display(_source);
            _guide.Text = Get((recipient ? "protect_certificate_" : "protect_password_") +
                (decrypt ? "decrypt_guide" : "encrypt_guide"));
            if (!recipient) _guide.Text += " " + Get(decrypt ? "protect_detect_algorithm" : "protect_password_hint");
            _passFields.Visibility = Visible(!recipient);
            _keyField.Visibility = _confirmField.Visibility = Visible(!decrypt);
            _certFields.Visibility = Visible(recipient);
            _load.Visibility = Visible(!decrypt);
            _read.IsEnabled = canRead;
            _cardHint.Text = Policy == CertificateRecipientPolicy.CardPublicKey
                ? Get("protect_card_public_key_help") : Get(decrypt ? "protect_certificate_decrypt_help" : "protect_certificate_encrypt_help");
            if (!canRead && recipient) _cardHint.Text += " " + T("Pentru citire, selectează un eID conectat în Semnează.",
                "To read a card, select a connected eID on Sign.", "Для чтения выберите подключённую eID на странице подписания.");
            _keys.Visibility = Visible(_keys.Items.Count > 1);
            _recipient.Visibility = Visible(_certificate != null);
            _export.Visibility = Visible(_identity != null);
            _export.Content = Get(Policy == CertificateRecipientPolicy.CardPublicKey
                ? "protect_export_public_certificate" : "protect_export_certificate");
            _pinField.Visibility = Visible(decrypt && _identity != null);
            _form.IsEnabled = !_busy && !_finished && _output == null;
            _cancel.Content = Get(_finished || _output != null ? "saved_close" : "Action_Cancel");
            _cancel.IsEnabled = !_busy;
            _run.Visibility = Visible(!_finished);
            _run.Content = Get(_output != null ? "protect_save_file" : decrypt ? "protect_decrypt" : "protect_encrypt");
            var ready = recipient
                ? _certificate != null && (!decrypt || (_identity != null && HasText(_pin)))
                : HasText(_password) && (decrypt || HasText(_confirm));
            _run.IsEnabled = !_busy && !_finished && (_output != null || (_source.Length > 0 && ready));
        }

        private void Notice(string text, bool error = false)
        {
            _notice.Text = text;
            _notice.ToolTip = text;
            _notice.Foreground = error ? Ui.Danger : Ui.Muted;
            _notice.Visibility = Visible(text.Length != 0);
        }

        private void Busy(bool value)
        {
            _busy = value;
            if (value) Notice(Get("protect_working"));
            Refresh();
        }

        private void ClearSecrets()
        {
            _password.Clear();
            _confirm.Clear();
            _pin.Clear();
        }

        internal void Clear()
        {
            _busy = true;
            ClearSecrets();
            _certificate?.Dispose();
            _certificate = null;
            LegacyFileProtection.Clear(_output);
            _output = null;
        }

        private void ResetRecipient()
        {
            ClearSecrets();
            _certificate?.Dispose();
            _certificate = null;
            _card = null;
            _identity = null;
            _keys.Items.Clear();
            _recipient.Text = "";
            Notice("");
            Refresh();
        }

        private void Error(string? message = null)
        {
            ClearSecrets();
            Notice(message ?? Get("protect_error"), true);
        }

        private async Task ChooseSource()
        {
            try
            {
                var path = Pick(false);
                if (path != null) await SetSource(path);
            }
            catch (Exception) { Error(); }
        }

        private async Task SetSource(string path)
        {
            _source = "";
            ResetRecipient();
            try
            {
                _source = LocalFile(path);
                _busy = true;
                if (!_operationChosen)
                    _operation.SelectedIndex = _source.EndsWith(".p7m", StringComparison.OrdinalIgnoreCase) ? 1 : 0;
                _busy = false;
                await ResetMethod();
            }
            catch (Exception) { Busy(false); Error(); }
        }

        private async Task ResetMethod()
        {
            _compatibility.IsChecked = false;
            ResetRecipient();
            if (!Decrypt || _source.Length == 0) return;
            Busy(true);
            try
            {
                // Detection selects the visible method only. A failed operation never tries another method.
                var source = _source;
                _method.SelectedIndex = await Task.Run(() => LegacyFileProtection.IsRecipientEnvelope(source)) ? 1 : 0;
                Notice("");
            }
            catch (Exception) { _source = ""; Error(); }
            finally { Busy(false); }
        }

        private async Task Import()
        {
            try
            {
                var path = Pick(true);
                if (path == null) return;
                Busy(true);
                ResetRecipient();
                var policy = Policy;
                var local = LocalFile(path);
                SetRecipient(await Task.Run(() => LegacyFileProtection.LoadRecipient(local, policy)));
            }
            catch (Exception) { ResetRecipient(); Error(); }
            finally { Busy(false); }
        }

        private bool StillSelected(LegacyCertificate card) =>
            _selected() is { Family: null } current && current.Reader == card.Reader && current.Sha256 == card.Sha256;

        private async Task ReadCard()
        {
            ResetRecipient();
            if (_selected() is not { Family: null } card) { Error(Get("protect_no_key")); return; }
            var policy = Policy;
            Busy(true);
            try
            {
                var choices = await Task.Run(() => _readPublicKeys(card, policy));
                if (!StillSelected(card) || choices.Count == 0) { Error(Get("protect_no_key")); return; }
                _card = card;
                foreach (var identity in choices)
                {
                    var label = Display(identity.Label) + " · SHA-256 " + identity.Fingerprint.Substring(0, 16) + "…";
                    _keys.Items.Add(new ComboBoxItem { Tag = identity, Content = label });
                }
                Notice("");
                if (choices.Count == 1) _keys.SelectedIndex = 0;
                else Notice(T("Alege certificatul de criptare.", "Choose the encryption certificate.",
                    "Выберите сертификат шифрования."));
            }
            catch (Exception) { ResetRecipient(); Error(); }
            finally { Busy(false); }
        }

        private void SelectIdentity()
        {
            if (_keys.SelectedItem is not ComboBoxItem { Tag: CardEncryptionIdentity identity }) return;
            ClearSecrets();
            try
            {
                if (_card == null || !StillSelected(_card) || identity.RecipientPolicy != Policy)
                    throw new InvalidOperationException();
                _identity = identity;
                SetRecipient(LegacyFileProtection.LoadRecipient(identity));
            }
            catch (Exception) { ResetRecipient(); Error(Get("protect_no_key")); }
            Refresh();
        }

        private void SetRecipient(X509Certificate2 certificate)
        {
            _certificate?.Dispose();
            _certificate = certificate;
            using var hash = SHA256.Create();
            var fingerprint = BitConverter.ToString(hash.ComputeHash(certificate.RawData)).Replace("-", "");
            if (_identity != null && !string.Equals(_identity.Fingerprint, fingerprint, StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException();
            _recipient.Text = Get("protect_recipient") + " · " + Display(certificate.GetNameInfo(X509NameType.SimpleName, false)) +
                "\n" + Get("CardIssuer.Text") + " · " + Display(certificate.GetNameInfo(X509NameType.SimpleName, true)) +
                $"\n{certificate.NotBefore:d} – {certificate.NotAfter:d}\n{MoldSign.Desktop.CertificateFingerprint.Labelled(fingerprint)}" +
                (_card == null ? "" : "\n" + Get("CardReader.Text") + " · " + Display(_card.Reader));
            Notice("");
        }

        private async Task Export()
        {
            if (_identity is not { } identity) return;
            ClearSecrets();
            try
            {
                var path = Destination("certificate-" + identity.Fingerprint.Substring(0, 16) + ".cer", ".cer");
                if (path == null) return;
                Busy(true);
                await Task.Run(() => ProtectedFileIO.SaveNew(path, identity.Certificate));
                Notice(Get("protect_saved"));
            }
            catch (Exception) { Error(); }
            finally { Busy(false); }
        }

        private async Task Submit()
        {
            if (_busy || _finished || !_run.IsEnabled) return;
            if (_output != null) { await Save(); return; }
            var source = _source;
            var decrypt = Decrypt;
            var recipient = Recipient;
            var policy = Policy;
            var keyBits = _keySize.SelectedIndex switch { 0 => 128, 1 => 192, _ => 256 };
            var card = _card;
            var identity = _identity;
            var certificate = _certificate;
            if (recipient && card != null && !StillSelected(card))
            {
                ResetRecipient();
                Error(Get("protect_no_key"));
                return;
            }
            var secret = recipient ? (decrypt ? _pin.Password : "") : _password.Password;
            if (!recipient && !decrypt && secret != _confirm.Password) { Error(Get("protect_mismatch")); return; }
            if (recipient && decrypt)
            {
                if (card == null || identity == null || identity.RecipientPolicy != policy)
                {
                    ResetRecipient();
                    Error(Get("protect_no_key"));
                    return;
                }
                if (!LegacyFileProtection.IsValidPin(identity, secret))
                {
                    Error(T("PIN-ul nu respectă formatul cheii. Nu s-a trimis nicio comandă PIN.",
                        "PIN format does not match the key. No PIN command was sent.",
                        "Формат PIN-кода не соответствует ключу. Команда проверки PIN-кода не отправлена."));
                    return;
                }
            }
            Busy(true);
            ClearSecrets();
            try
            {
                _output = await Task.Run(() =>
                {
                    if (!recipient) return decrypt ? LegacyFileProtection.Decrypt(source, secret)
                        : LegacyFileProtection.Encrypt(source, secret, keyBits);
                    return decrypt ? LegacyFileProtection.Decrypt(source, _service, card!, identity!, secret, policy)
                        : LegacyFileProtection.Encrypt(source, certificate!, policy);
                });
                Notice(Get("protect_ready"));
            }
            catch (Exception error)
            {
                if (recipient && decrypt)
                {
                    // An interrupted VERIFY may already have spent an attempt. End this request.
                    _finished = true;
                    var message = error switch
                    {
                        CardException { Kind: CardErrorKind.WrongPin, RemainingAttempts: int attempts } =>
                            Get("Error_WrongPin") + " " + Format("Pin_Attempts", attempts),
                        CardException { Kind: CardErrorKind.WrongPin } => Get("Error_WrongPin"),
                        CardException { Kind: CardErrorKind.PinBlocked } => Get("Error_PinBlocked"),
                        _ => T("Decriptarea a eșuat. Dacă PIN-ul a fost trimis, este posibil să se fi consumat o încercare.",
                            "Decryption failed. A PIN command may have used an attempt.",
                            "Расшифровка не удалась. Команда проверки PIN-кода могла израсходовать попытку.")
                    };
                    Error(message);
                }
                else Error();
            }
            finally { secret = ""; Busy(false); }
        }

        private async Task Save()
        {
            if (_output is not { } output) return;
            try
            {
                var name = Path.GetFileName(_source);
                if (Decrypt)
                {
                    foreach (var suffix in new[] { PasswordFileProtection.Suffix, CertificateFileProtection.Suffix })
                        if (name.EndsWith(suffix, StringComparison.OrdinalIgnoreCase))
                        {
                            name = name.Substring(0, name.Length - suffix.Length);
                            break;
                        }
                    name = "decrypted-" + name;
                }
                else name += Recipient ? CertificateFileProtection.Suffix : PasswordFileProtection.Suffix;
                var destination = Destination(name, Decrypt ? "" : ".p7m");
                if (destination == null) return;
                Busy(true);
                await Task.Run(() => ProtectedFileIO.SaveNew(destination, output));
                LegacyFileProtection.Clear(output);
                _output = null;
                _finished = true;
                Notice(Get("protect_saved") + " · " + Display(destination));
            }
            catch (Exception) { Error(T("Alege un nume nou într-un dosar local în care poți salva fișiere.",
                "Choose a new name in a writable local folder.", "Выберите новое имя в доступной локальной папке.")); }
            finally { Busy(false); }
        }

        private string? Pick(bool certificate)
        {
            if (_pickPath != null) return _pickPath(certificate);
            var dialog = new OpenFileDialog
            {
                Title = Get(certificate ? "protect_choose_certificate" : "protect_choose_file"),
                Filter = certificate ? "X.509 DER|*.cer;*.der" : T("Toate fișierele", "All files", "Все файлы") + "|*.*",
                AddExtension = false, Multiselect = false, RestoreDirectory = true, DereferenceLinks = false
            };
            return dialog.ShowDialog(this) == true ? dialog.FileName : null;
        }

        private string? Destination(string name, string extension)
        {
            var chosen = _savePath == null ? PickDestination(name, extension) : _savePath(name, extension);
            if (chosen == null) return null;
            var path = LocalFile(chosen);
            if (string.Equals(_source, path, StringComparison.OrdinalIgnoreCase) || File.Exists(path) || Directory.Exists(path))
                throw new IOException();
            return path;
        }

        private string? PickDestination(string name, string extension)
        {
            var dialog = new SaveFileDialog
            {
                Title = Get("protect_save_copy"), FileName = name,
                Filter = extension == "" ? T("Toate fișierele", "All files", "Все файлы") + "|*.*" : extension + "|*" + extension,
                AddExtension = extension != "", DefaultExt = extension, OverwritePrompt = false,
                RestoreDirectory = true, DereferenceLinks = false
            };
            return dialog.ShowDialog(this) == true ? dialog.FileName : null;
        }

        // Check only the chosen path and its ancestors. No directory enumeration, remote drives,
        // alternate streams, device paths or redirection through a directory junction.
        private static string LocalFile(string path)
        {
            if (path.Length <= 3 || path[1] != ':' || path[2] != '\\' || path.IndexOf(':', 2) >= 0 ||
                path.Any(c => char.IsControl(c) || char.GetUnicodeCategory(c) is UnicodeCategory.Format
                    or UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator))
                throw new IOException();
            var full = Path.GetFullPath(path);
            var root = Path.GetPathRoot(full)!;
            if (new DriveInfo(root).DriveType is not (DriveType.Fixed or DriveType.Removable)) throw new IOException();
            var offset = root.Length;
            while ((offset = full.IndexOf('\\', offset)) >= 0)
            {
                if ((File.GetAttributes(full.Substring(0, offset)) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException();
                offset++;
            }
            return full;
        }
    }
}
