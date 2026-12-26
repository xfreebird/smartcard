using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MoldSign.Core;
using MoldSign.Desktop.Identity;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>A temporary view of one selected reader-backed eID. No saved-card or PIN path.</summary>
internal static class CardIdentityWindow
{
    internal static void Show(Window owner, LegacySigningService service, SigningPage page,
        LegacyCertificate selected, CancellationToken session, Action? requestPinChange = null,
        Func<string?>? choosePhoto = null)
    {
        if (!LegacySigningService.CanReadIdentityDocument(selected) ||
            page.SelectedReaderEvent(selected) is not { } readerEvent) return;
        using var stop = CancellationTokenSource.CreateLinkedTokenSource(session);
        var token = stop.Token;
        var open = true;
        var busy = false;
        var finished = false;
        var choosing = false;
        // The same certificate can be removed and reinserted between two polls.
        // Bind this view to the insertion as well as the immutable reader and DER.
        bool Live() => open && !session.IsCancellationRequested && !token.IsCancellationRequested &&
            page.SelectedReaderEvent(selected) == readerEvent;
        if (!Live()) return;

        var dialog = PhoneController.WindowFor(owner, Get("identity_title"), "CardDetailsDialog", 660);
        dialog.SizeToContent = SizeToContent.Manual;
        dialog.Height = Math.Min(720, SystemParameters.WorkArea.Height);
        var close = Ui.Button(Get("saved_close"), dialog.Close);
        close.IsCancel = true;
        Action? requestRead = null, requestPhoto = null, removePhoto = null;
        var read = Ui.Button(Get("identity_read"), () => requestRead?.Invoke(), primary: true);
        AutomationProperties.SetAutomationId(read, "IdentityRead");
        var number = Entry("identity_number", "IdentityNumber", 64);
        var birth = Entry("identity_birth", "IdentityBirth", 32);
        var expiry = Entry("identity_expiry", "IdentityExpiry", 32);
        var dates = new UniformGrid { Columns = 2 };
        var left = Labeled(birth, "identity_birth");
        left.Margin = new Thickness(0, 0, 12, 0);
        dates.Children.Add(left);
        dates.Children.Add(Labeled(expiry, "identity_expiry"));
        var status = Ui.Text("", 13, Ui.Muted);
        var reference = new Image { Stretch = Stretch.Uniform, MaxHeight = 240, Visibility = Visibility.Collapsed };
        AutomationProperties.SetName(reference, T("Fotografie de referință", "Reference photo", "Фото для сверки"));
        var choose = Ui.Button(T("Alege o fotografie…", "Choose photo…", "Выбрать фото…"), () => requestPhoto?.Invoke());
        AutomationProperties.SetAutomationId(choose, "IdentityChoosePhoto");
        var remove = Ui.Button(T("Elimină fotografia", "Remove photo", "Убрать фото"), () => removePhoto?.Invoke());
        remove.Visibility = Visibility.Collapsed;
        remove.Margin = new Thickness(8, 0, 0, 0);
        var photoButtons = new WrapPanel { Children = { choose, remove } };
        var entry = Ui.Stack(
            Ui.Text(Get("identity_manual"), 16, bold: true),
            Ui.Text(T("Copiază cele trei date de pe card. Poți deschide o fotografie JPEG sau PNG ca reper. Completezi câmpurile manual.",
                "Copy the three details printed on the card. You can open a JPEG or PNG for reference and fill in the fields by hand.",
                "Перепишите три значения с карты. Для сверки можно открыть фото JPEG или PNG и заполнить поля вручную."), 13, Ui.Muted),
            photoButtons, reference,
            Labeled(number, "identity_number"), dates,
            Ui.Text(Get("identity_date_hint") + " · " + Get("identity_expiry_hint"), 13, Ui.Muted));
        var form = Ui.Card(Ui.Stack(entry, status));
        var panel = new Border { Child = form };
        var details = new CardDetailsView(selected.Details, true, managePin: requestPinChange == null ? null : () =>
        {
            if (!Live() || busy) return;
            requestPinChange();
            dialog.Close();
        });
        var body = Ui.Stack(panel, details);
        PhoneController.Content(dialog, body, close, read);

        IdentityDocumentFields? Entered() => IdentityEntry.Manual(number.Text, birth.Text, expiry.Text);

        void Update()
        {
            if (!Live() || busy || finished) return;
            var complete = Entered() != null;
            read.IsEnabled = complete;
            var invalid = !complete && number.Text.Length > 0 && birth.Text.Length > 0 && expiry.Text.Length > 0;
            status.Foreground = invalid ? Ui.Danger : Ui.Muted;
            status.Text = Get(invalid ? "identity_invalid" : "identity_review");
        }

        void Working(bool value)
        {
            busy = value;
            entry.IsEnabled = details.IsEnabled = !value;
            read.IsEnabled = !value && !finished && Entered() != null;
        }

        void ClearPhoto()
        {
            reference.Source = null;
            reference.Visibility = remove.Visibility = Visibility.Collapsed;
        }

        void ClearInputs()
        {
            ClearPhoto();
            number.Clear();
            birth.Clear();
            expiry.Clear();
        }

        void Hide()
        {
            if (!open) return;
            open = false;
            page.SignerChanged -= Changed;
            page.WatchIdentity(null);
            stop.Cancel();
            ClearInputs();
            panel.Child = null;
            body.Children.Clear();
        }

        void Changed()
        {
            if (!Live()) Invalidate();
        }

        void Invalidate()
        {
            if (!open) return;
            Hide();
            // A native file picker may still own the modal loop.
            if (!choosing) dialog.Close();
        }

        async Task<bool> ConfirmAsync()
        {
            if (Live() && await page.ConfirmReaderAsync(selected, readerEvent, token) && Live()) return true;
            if (open) dialog.Close();
            return false;
        }

        removePhoto = ClearPhoto;
        requestPhoto = async () =>
        {
            if (!Live() || busy || finished) return;
            Working(true);
            try
            {
                choosing = true;
                string? path;
                try { path = choosePhoto == null ? PickPhoto(dialog) : choosePhoto(); }
                finally
                {
                    choosing = false;
                    if (!open && dialog.IsVisible) dialog.Close();
                }
                if (!Live() || path == null) return;
                ClearPhoto();
                var image = await Task.Run(() => LoadPhoto(path, token), token);
                if (!await ConfirmAsync()) return;
                reference.Source = image;
                reference.Visibility = remove.Visibility = Visibility.Visible;
                reference.BringIntoView();
                status.Foreground = Ui.Muted;
                status.Text = Get("identity_review");
            }
            catch (Exception)
            {
                if (!Live()) return;
                ClearPhoto();
                status.Foreground = Ui.Danger;
                status.Text = T("Alege o fotografie locală JPEG sau PNG de cel mult 16 MiB și 50 megapixeli.",
                    "Choose a local JPEG or PNG up to 16 MiB and 50 megapixels.",
                    "Выберите локальное фото JPEG или PNG до 16 МиБ и 50 мегапикселей.");
            }
            finally { if (Live()) Working(false); }
        };

        // Never attach this to TextChanged, Enter in a text box, or the photo picker.
        requestRead = async () =>
        {
            if (!Live() || busy || finished || Entered() is not { } fields) return;
            Working(true);
            status.Foreground = Ui.Brand;
            status.Text = Get("identity_reading");
            status.BringIntoView();
            try
            {
                if (!await ConfirmAsync()) return;
                var document = await Task.Run(() => service.ReadIdentityDocument(selected, fields.DocumentNumber,
                    fields.BirthDate, fields.ExpiryDate, token), token);
                if (!Live()) return;
                ClearInputs();
                var portrait = await Task.Run(() => PhoneIdentityWindow.Decode(document), token);
                if (!await ConfirmAsync()) return;
                var picture = new Border
                {
                    Width = 138, Height = 178, Background = Ui.Canvas, VerticalAlignment = VerticalAlignment.Top,
                    Margin = new Thickness(0, 0, 16, 0),
                    Child = portrait == null ? Ui.Text(Get("identity_photo_unavailable"), 13, Ui.Muted)
                        : new Image { Source = portrait, Stretch = Stretch.Uniform }
                };
                var values = new DockPanel { Children = { picture, PhoneIdentityWindow.Fields(document) } };
                panel.Child = Ui.Card(Ui.Stack(Ui.Text(Get("identity_chip"), 16, bold: true), values,
                    Ui.Text(T("Datele sunt afișate temporar. Închide fereastra pentru a le ascunde.",
                        "These details are temporary. Close the window to hide them.",
                        "Данные показаны временно. Закройте окно, чтобы скрыть их."), 13, Ui.Muted)));
                finished = true;
                read.Visibility = Visibility.Collapsed;
                close.Focus();
                panel.BringIntoView();
            }
            catch (Exception error)
            {
                if (!Live()) return;
                status.Foreground = Ui.Danger;
                status.Text = Get(Failure(error));
                status.BringIntoView();
                if (error is TravelDocumentException { Failure: TravelDocumentFailure.WrongCard or TravelDocumentFailure.ConnectionLost })
                {
                    ClearInputs();
                    finished = true;
                    entry.Visibility = read.Visibility = Visibility.Collapsed;
                }
            }
            finally { if (Live()) Working(false); }
        };

        number.TextChanged += (_, _) => Update();
        birth.TextChanged += (_, _) => Update();
        expiry.TextChanged += (_, _) => Update();
        Update();
        page.SignerChanged += Changed;
        page.WatchIdentity(Invalidate);
        dialog.Closing += (_, _) => Hide();
        dialog.Closed += (_, _) => Hide();
        using var registration = session.Register(Changed);
        try { if (Live()) dialog.ShowDialog(); }
        finally { Hide(); }
    }

    private static string Failure(Exception error) => (error as TravelDocumentException)?.Failure switch
    {
        TravelDocumentFailure.WrongCard => "identity_mismatch",
        TravelDocumentFailure.AuthenticationFailed => "identity_auth_failed",
        TravelDocumentFailure.InvalidInput => "identity_invalid",
        TravelDocumentFailure.ReaderBusy => "identity_reader_busy",
        TravelDocumentFailure.ApplicationUnavailable => "identity_unavailable",
        TravelDocumentFailure.FileUnavailable => "identity_missing_data",
        TravelDocumentFailure.IntegrityFailed or TravelDocumentFailure.InvalidDocument or
            TravelDocumentFailure.InvalidResponse => "identity_integrity",
        _ => "identity_failed"
    };

    private static TextBox Entry(string label, string id, int limit)
    {
        var input = Ui.Field(Get(label));
        input.MaxLength = limit;
        input.IsUndoEnabled = false;
        AutomationProperties.SetAutomationId(input, id);
        return input;
    }

    private static StackPanel Labeled(TextBox input, string label)
    {
        input.Margin = new Thickness(0, 4, 0, 0);
        return new StackPanel { Children = { Ui.Text(Get(label), 13, bold: true), input } };
    }

    // .NET Framework's WPF file picker cannot opt out of the Windows recent-files list.
    // Use the native dialog with OFN_DONTADDTORECENT and never persist an image URI.
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct OpenFileName
    {
        internal int Size;
        internal IntPtr Owner, Instance;
        internal string Filter;
        internal IntPtr CustomFilter;
        internal int MaxCustomFilter, FilterIndex;
        internal IntPtr File;
        internal int MaxFile;
        internal IntPtr FileTitle;
        internal int MaxFileTitle;
        internal IntPtr InitialDirectory, Title;
        internal int Flags;
        internal ushort FileOffset, ExtensionOffset;
        internal IntPtr DefaultExtension, CustomData, Hook, TemplateName, Reserved;
        internal int ReservedValue, FlagsEx;
    }

    [DllImport("comdlg32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern bool GetOpenFileNameW(ref OpenFileName dialog);

    private static string? PickPhoto(Window dialog)
    {
        const int noRecent = 0x02000000, noShortcuts = 0x00100000, explorer = 0x00080000,
            existingFile = 0x1000, existingPath = 0x0800, noChangeDirectory = 8, hideReadOnly = 4;
        var name = new char[260];
        var buffer = GCHandle.Alloc(name, GCHandleType.Pinned);
        try
        {
            var picker = new OpenFileName
            {
                Size = Marshal.SizeOf(typeof(OpenFileName)), Owner = new WindowInteropHelper(dialog).Handle,
                Filter = "JPEG, PNG\0*.jpg;*.jpeg;*.png\0\0", FilterIndex = 1,
                File = buffer.AddrOfPinnedObject(), MaxFile = name.Length,
                Flags = noRecent | noShortcuts | explorer | existingFile | existingPath | noChangeDirectory | hideReadOnly
            };
            if (!GetOpenFileNameW(ref picker)) return null;
            return new string(name, 0, Array.IndexOf(name, '\0'));
        }
        finally
        {
            Array.Clear(name, 0, name.Length);
            buffer.Free();
        }
    }

    private static BitmapSource LoadPhoto(string path, CancellationToken token)
    {
        const int limit = 16 * 1024 * 1024, longest = 2400;
        if (path.Length < 4 || path[1] != ':' || path[2] != '\\' || path.IndexOf(':', 2) >= 0 ||
            new DriveInfo(path.Substring(0, 3)).DriveType is not (DriveType.Fixed or DriveType.Removable or DriveType.Ram))
            throw new InvalidDataException();
        var file = new FileInfo(path);
        for (var folder = file.Directory; folder != null; folder = folder.Parent)
            if ((folder.Attributes & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException();
        if ((file.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Offline | FileAttributes.Device)) != 0)
            throw new InvalidDataException();

        token.ThrowIfCancellationRequested();
        using var input = file.Open(FileMode.Open, FileAccess.Read, FileShare.Read);
        if (input.Length is < 8 or > limit) throw new InvalidDataException();
        var data = new byte[checked((int)input.Length)];
        try
        {
            for (var at = 0; at < data.Length;)
            {
                token.ThrowIfCancellationRequested();
                var count = input.Read(data, at, data.Length - at);
                if (count == 0) throw new EndOfStreamException();
                at += count;
            }

            // Stream-only images bypass WPF's URI cache. IgnoreImageCache would try
            // to evict a null UriSource during BitmapImage.EndInit().
            const BitmapCreateOptions options = BitmapCreateOptions.IgnoreColorProfile;
            using var header = new MemoryStream(data, writable: false);
            BitmapDecoder decoder = data[0] == 0xff && data[1] == 0xd8 && data[2] == 0xff
                ? new JpegBitmapDecoder(header, options | BitmapCreateOptions.DelayCreation, BitmapCacheOption.None)
                : BitConverter.ToUInt64(data, 0) == 0x0a1a0a0d474e5089UL
                    ? new PngBitmapDecoder(header, options | BitmapCreateOptions.DelayCreation, BitmapCacheOption.None)
                    : throw new InvalidDataException();
            if (decoder.Frames.Count != 1) throw new InvalidDataException();
            var frame = decoder.Frames[0];
            var w = frame.PixelWidth;
            var h = frame.PixelHeight;
            if (w is < 1 or > 12000 || h is < 1 or > 12000 || (long)w * h > 50_000_000)
                throw new InvalidDataException();

            token.ThrowIfCancellationRequested();
            using var source = new MemoryStream(data, writable: false);
            var image = new BitmapImage();
            image.BeginInit();
            image.StreamSource = source;
            image.CreateOptions = options;
            image.CacheOption = BitmapCacheOption.OnLoad;
            if (w >= h) image.DecodePixelWidth = Math.Min(w, longest);
            else image.DecodePixelHeight = Math.Min(h, longest);
            image.EndInit();
            if (image.PixelWidth > longest || image.PixelHeight > longest) throw new InvalidDataException();
            image.Freeze();
            return image;
        }
        finally { Array.Clear(data, 0, data.Length); }
    }
}
