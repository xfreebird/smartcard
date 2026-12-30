using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using MoldSign.Core;
using MoldSign.Desktop;
using VectorPath = System.Windows.Shapes.Path;
using Face = MoldSign.Core.LegacySignCarousel.Face;
using static MoldSign.Legacy.CardDetailsView;

namespace MoldSign.Legacy;

/// <summary>One centered card at a time. Only user actions change the chosen signing identity.</summary>
internal sealed class CardWalletView : Grid
{
    // One size for no card, an ID card and a token: nothing under the wallet moves when they change.
    private const double FaceWidth = 352, DotsHeight = 26, PickerHeight = 38;
    private const double W = 400, H = W / 1.61803398875;
    private readonly Action _refresh, _details, _selected;
    private Face[] _choices = [];
    private Face? _current;
    private LegacyCertificate? _refreshSelection;
    private ContextMenu? _picker;
    private Button? _face, _tokenOptions;
    private string _state = "";
    private bool _busy, _needsChoice;

    internal CardWalletView(Action refresh, Action details, Action selected)
    {
        _refresh = refresh;
        _details = details;
        _selected = selected;
        AutomationProperties.SetAutomationId(this, "CardCarouselViewport");
        PreviewKeyDown += (_, e) =>
        {
            if (_busy || _choices.Length < 2 || e.Key is not (Key.Left or Key.Right)) return;
            e.Handled = true;
            Choose(Array.IndexOf(_choices, _current) + (e.Key == Key.Left ? -1 : 1));
        };
    }

    internal Action<Button>? TokenOptionsRequested { get; set; }

    internal LegacyCertificate? Selected => _current?.Connected;
    internal IReadOnlyList<LegacyCertificate> Connected => [.. _choices.Select(page => page.Connected).OfType<LegacyCertificate>()];

    /// <summary>Turns to a connected card or token, for an action chosen in Settings.</summary>
    internal bool Select(LegacyCertificate certificate)
    {
        var index = Array.FindIndex(_choices, page => ReferenceEquals(page.Connected, certificate));
        if (_busy || index < 0) return false;
        if (!ReferenceEquals(Selected, certificate)) Choose(index);
        return ReferenceEquals(Selected, certificate);
    }

    internal LegacyCardDetails? SavedPreview => _current?.Connected == null ? _current?.Details : null;
    internal LegacyCardDetails? SavedChoice { get; set; }
    /// <summary>The certificate picker. The page puts it beside the card's actions, in one row of fixed height.</summary>
    internal Grid PickerRow { get; } = new() { MinHeight = PickerHeight, Margin = new Thickness(6, 0, 6, 0) };

    internal void Update(IReadOnlyList<LegacyCertificate> choices, string state, bool busy = false,
        IReadOnlyList<LegacyCardDetails>? saved = null)
    {
        var previous = Selected ?? _refreshSelection;
        _busy = busy;
        _state = Ui.Translate(state);
        _current = null;
        _refreshSelection = busy ? previous : null;
        if (busy)
        {
            _choices = [];
            Render();
            return;
        }

        var carousel = LegacySignCarousel.Create(choices, saved, previous, SavedChoice);
        _choices = carousel.Pages.ToArray();
        _current = carousel.Selected;
        SavedChoice = carousel.Choice;
        _needsChoice = _current == null && _choices.Length != 0;
        Render();
    }

    private void Choose(int index)
    {
        if (_busy || index < 0 || index >= _choices.Length) return;
        _current = _choices[index];
        SavedChoice = _current.Connected?.Family == null ? _current.Details : null;
        _needsChoice = false;
        Render();
        _face?.Focus();
        _selected();
    }

    private static string Describe(Face page)
    {
        var c = page.Details;
        var source = page.Connected is { } card ? Display(card.Reader) : TextCatalog.Get("HomeCardSaved");
        return $"{Display(c.SigningHolder)} · {c.NotAfter:dd MM yyyy} · {CertificateFingerprint.Short(c.Sha256)} · {source}";
    }

    private void Render()
    {
        if (_picker != null) _picker.IsOpen = false;
        if (_tokenOptions?.ContextMenu is { } tokenMenu) tokenMenu.IsOpen = false;
        _tokenOptions = null;
        _picker = null;
        _face = null;
        Children.Clear();
        PickerRow.Children.Clear();
        var current = _current;
        var sample = current ?? _choices.FirstOrDefault();
        const double width = FaceWidth;
        MaxWidth = width + 88;
        var panel = new StackPanel();
        Children.Add(panel);
        var viewport = new Grid();
        viewport.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(44) });
        viewport.ColumnDefinitions.Add(new ColumnDefinition());
        viewport.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(44) });
        panel.Children.Add(viewport);
        var refresh = Ui.IconButton("refresh", "Recitește cardul", _refresh);
        refresh.IsEnabled = !_busy;
        refresh.VerticalAlignment = VerticalAlignment.Top;
        refresh.HorizontalAlignment = HorizontalAlignment.Right;
        AutomationProperties.SetAutomationId(refresh, "CardReread");
        SetColumn(refresh, 2);
        viewport.Children.Add(refresh);

        var index = Array.IndexOf(_choices, current);
        var multiple = _choices.Length > 1;
        var label = Ui.Translate("Alege certificatul de semnare");
        // The row for the pages keeps its place when there is only one.
        var dotsRow = new Grid { MinHeight = DotsHeight };
        panel.Children.Add(dotsRow);
        if (sample != null && (_needsChoice || multiple))
        {
            _picker = Menu();
            if (multiple) Paging(viewport, dotsRow, index);
            var picker = Ui.Button(label, OpenMenu);
            picker.MaxWidth = width;
            picker.IsEnabled = !_busy;
            picker.HorizontalAlignment = HorizontalAlignment.Center;
            picker.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            var text = Ui.Text("", 14);
            text.Text = current == null ? label : CertificateFingerprint.Short(current.Details.Sha256);
            if (current != null) text.FontFamily = new FontFamily("Consolas");
            picker.Content = Ui.Row(text, Ui.Icon("down", 14, Ui.Muted));
            AutomationProperties.SetAutomationId(picker, "WalletCertificate");
            AutomationProperties.SetName(picker, current == null ? label : Describe(current));
            if (current != null) picker.ToolTip = CertificateFingerprint.Labelled(current.Details.Sha256);
            _picker.PlacementTarget = picker;
            PickerRow.Children.Add(picker);
        }

        if (sample == null)
        {
            var placeholder = new Viewbox { Child = Placeholder(), Stretch = Stretch.Uniform, MaxWidth = width };
            SetColumn(placeholder, 1);
            viewport.Children.Add(placeholder);
            return;
        }

        var saved = SavedPreview != null;
        var issue = current == null ? null : ValidityIssue(current.Details);
        var status = saved ? TextCatalog.Get("HomeCardSaved") : issue ??
            (current == null ? label : Ui.Translate("Pregătit pentru semnare"));
        // Without a selection an empty card would look like one that is still being read.
        FrameworkElement face = sample.Connected?.Family is { } family
            ? TokenFace(family, current?.Connected, status, issue != null, _busy, _choices.Count(c =>
                c.Connected?.Reader == _choices[0].Connected?.Reader && c.Connected?.Family == family))
            : current == null ? Placeholder(label, "Folosește săgețile sau lista de mai jos.")
            : IdentityFace(current.Details, status, !saved && issue != null, _busy, saved);
        _face = Ui.Button("", () =>
        {
            if (!ReferenceEquals(current, _current) || _busy) return;
            if (current == null) OpenMenu();
            else _details();
        });
        _face.Content = new Viewbox { Child = face, Stretch = Stretch.Uniform, MaxWidth = width };
        _face.Padding = _face.BorderThickness = new Thickness(0);
        _face.HorizontalAlignment = HorizontalAlignment.Center;
        _face.Background = Brushes.Transparent;
        _face.IsEnabled = !_busy;
        _face.ToolTip = current == null ? label : Ui.Translate("Detalii certificat") + "\n" +
            (current.Connected is { } live ? Display(live.Reader) : status);
        AutomationProperties.SetAutomationId(_face, $"WalletCard{Math.Max(0, index) + 1}");
        AutomationProperties.SetName(_face, current == null ? label : Describe(current));
        AutomationProperties.SetItemStatus(_face, status);
        var faceHost = new Grid { MaxWidth = width, HorizontalAlignment = HorizontalAlignment.Stretch };
        faceHost.Children.Add(_face);
        var token = sample.Connected?.Family != null;
        if (token || current != null)
        {
            // Separate sibling buttons keep the face and its menu independently reachable by keyboard.
            var name = TextCatalog.Get(token ? "token_options" : "card_actions");
            var options = Ui.Button("", () => { }, primary: true);
            options.ToolTip = name;
            options.Content = Ui.Icon("more", token ? 19 : 17, Brushes.White);
            // Smaller on an ID card, whose issuer is printed just above this corner.
            options.Width = options.Height = token ? 36 : 30;
            options.MinWidth = options.MinHeight = 0;
            options.Padding = new Thickness(0);
            options.HorizontalAlignment = HorizontalAlignment.Right;
            options.VerticalAlignment = VerticalAlignment.Bottom;
            options.Margin = token ? new Thickness(0, 0, 14, 14) : new Thickness(0, 0, 10, 9);
            options.Background = token ? Paint(0, 64) : Paint(0x283A8C, 230);
            options.Foreground = Brushes.White;
            options.BorderBrush = Paint(0xFFFFFF, 64);
            options.IsEnabled = !_busy && (!token || current?.Connected != null);
            if (token && current?.Connected == null) options.Visibility = Visibility.Hidden; // no certificate is chosen yet
            AutomationProperties.SetAutomationId(options, token ? "TokenFaceOptions" : "SignCardOptions");
            AutomationProperties.SetName(options, name);
            options.Click += (_, _) =>
            {
                if (ReferenceEquals(current, _current) && !_busy) TokenOptionsRequested?.Invoke(options);
            };
            _tokenOptions = options;
            faceHost.Children.Add(options);
        }
        SetColumn(faceHost, 1);
        viewport.Children.Add(faceHost);
    }

    private void OpenMenu()
    {
        if (!_busy && _picker != null) _picker.IsOpen = true;
    }

    private ContextMenu Menu()
    {
        var menu = new ContextMenu { Placement = PlacementMode.Bottom, Background = Ui.Surface,
            Foreground = Ui.Ink, BorderBrush = Ui.Stroke };
        for (var i = 0; i < _choices.Length; i++)
        {
            var index = i;
            var choice = _choices[i];
            var caption = Describe(choice);
            var item = new MenuItem
            {
                Header = new TextBlock { Text = caption, TextWrapping = TextWrapping.Wrap, MaxWidth = 440 },
                IsChecked = choice == _current, ToolTip = CertificateFingerprint.Labelled(choice.Details.Sha256)
            };
            AutomationProperties.SetAutomationId(item, $"WalletCertificate{i + 1}");
            AutomationProperties.SetName(item, caption);
            item.Click += (_, _) => { if (menu == _picker) Choose(index); };
            menu.Items.Add(item);
        }
        return menu;
    }

    private void Paging(Grid viewport, Grid row, int index)
    {
        var pages = _choices;
        void SelectPage(int target)
        {
            // Ignore controls from a previous insertion or metadata snapshot.
            if (ReferenceEquals(pages, _choices)) Choose(target);
        }
        void Arrow(string icon, string name, string id, int column, int target)
        {
            if (target < 0 || target >= pages.Length) return;
            var arrow = Ui.IconButton(icon, name, () => SelectPage(target));
            arrow.IsEnabled = !_busy;
            arrow.HorizontalAlignment = HorizontalAlignment.Center;
            AutomationProperties.SetAutomationId(arrow, id);
            SetColumn(arrow, column);
            viewport.Children.Add(arrow);
        }
        Arrow("previous", TextCatalog.Get("Wallet_Previous"), "CardPrevious", 0, index - 1);
        Arrow("next", TextCatalog.Get("Wallet_Next"), "CardNext", 2, index + 1);
        var dots = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 4, 0, 0) };
        for (var i = 0; i < _choices.Length; i++)
        {
            var target = i;
            var button = Ui.Button("", () => SelectPage(target));
            button.IsEnabled = !_busy;
            button.Background = Brushes.Transparent;
            button.Padding = button.BorderThickness = new Thickness(0);
            button.MinHeight = button.Height = button.Width = 22;
            button.Content = new Ellipse { Width = 7, Height = 7, Fill = Ui.Brand, Opacity = index == i ? 1 : 0.3 };
            button.ToolTip = Describe(_choices[i]);
            AutomationProperties.SetAutomationId(button, $"CardPage{i + 1}");
            AutomationProperties.SetName(button, Describe(_choices[i]));
            if (index == i) AutomationProperties.SetItemStatus(button, Selected == null
                ? TextCatalog.Get("HomeCardSaved") : ValidityIssue(_choices[i].Details) ?? TextCatalog.Get("Wallet_UsedForSigning"));
            dots.Children.Add(button);
        }
        row.Children.Add(dots);
    }

    private Grid Placeholder(string? title = null, string? hint = null)
    {
        var box = new Grid { Width = FaceWidth, Height = FaceWidth / 1.61803398875 };
        box.Children.Add(new Rectangle { RadiusX = 13, RadiusY = 13, Stroke = Ui.Muted, Opacity = 0.6,
            StrokeDashArray = new DoubleCollection { 4, 3 }, StrokeThickness = 1.5 });
        var caption = Ui.Text(title ?? (_state.Length > 0 ? _state : "Conectează cititorul"), 15, bold: true);
        caption.TextAlignment = TextAlignment.Center;
        var body = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(16) };
        var icon = Ui.Icon(_busy ? "time" : "reader", 34, Ui.Muted);
        icon.Margin = new Thickness(0, 0, 0, 8);
        body.Children.Add(icon);
        body.Children.Add(caption);
        if (!_busy)
        {
            var note = Ui.Text(hint != null ? TextCatalog.T(hint, "Use the arrows or the list below.", "Используйте стрелки или список ниже.")
                : Ui.Translate("Conectează cititorul") == caption.Text
                ? "Conectează cititorul de carduri la un port USB."
                : "Lasă cardul în cititor până când apare pe ecran.", 12, Ui.Muted);
            note.Margin = new Thickness(0, 6, 0, 0);
            note.TextAlignment = TextAlignment.Center;
            body.Children.Add(note);
        }
        box.Children.Add(body);
        return box;
    }

    // Fixed artboard, colours and proportions from the WinUI IdCardFace and UsbTokenFace.
    private static Color Ink(int rgb, byte alpha = 255) =>
        Color.FromArgb(alpha, (byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);

    private static Brush Paint(int rgb, byte alpha = 255) => new SolidColorBrush(Ink(rgb, alpha));

    private static Canvas Surface(bool token)
    {
        var background = new LinearGradientBrush
        {
            StartPoint = new Point(0, token ? 1 : 0), EndPoint = new Point(1, token ? 0 : 1),
            GradientStops =
            {
                new GradientStop(Ink(token ? 0x142751 : 0xF4EAF0), 0),
                new GradientStop(Ink(token ? 0x1A4198 : 0xECEFF7), 0.5),
                new GradientStop(Ink(token ? 0x245CD3 : 0xF6F0E1), 1)
            }
        };
        var canvas = new Canvas { Width = W, Height = H, Background = background,
            Clip = new RectangleGeometry(new Rect(0, 0, W, H), 18, 18) };
        canvas.Children.Add(new Rectangle { Width = W, Height = H, RadiusX = 18, RadiusY = 18,
            Stroke = token ? Paint(0xFFFFFF, 46) : Paint(0x1E2230, 51), StrokeThickness = 1 });
        return canvas;
    }

    private static void Place(Canvas canvas, UIElement child, double x, double y)
    {
        Canvas.SetLeft(child, x);
        Canvas.SetTop(child, y);
        canvas.Children.Add(child);
    }

    private static TextBlock Label(string text, double size, int rgb, double width, bool bold = false) => new()
    {
        Text = text, Foreground = Paint(rgb), FontSize = size, MaxWidth = width,
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        TextTrimming = TextTrimming.CharacterEllipsis, TextWrapping = TextWrapping.NoWrap
    };

    internal static Canvas IdentityFace(LegacyCardDetails? details, string status, bool invalid, bool busy, bool saved = false)
    {
        var canvas = Surface(false);
        Guilloche(canvas, details?.Sha1);
        void Header(string primary, string secondary, int rgb, double x, double width)
        {
            Border Ruled(string text, double size, bool bold) => new()
            {
                Child = Label(text, size, rgb, 250, bold), BorderBrush = Paint(rgb),
                BorderThickness = new Thickness(0, 0, 0, 1), Padding = new Thickness(0, 0, 0, 1)
            };
            Place(canvas, new Viewbox
            {
                MaxWidth = width, StretchDirection = StretchDirection.DownOnly,
                Child = new StackPanel { Children = { Ruled(primary, 14.4, true), Ruled(secondary, 10.4, false) } }
            }, x, 15);
        }
        Header("REPUBLICA MOLDOVA", "REPUBLIC OF MOLDOVA", 0x283A8C, 18, 148);
        Header("CARTE DE IDENTITATE", "IDENTITY CARD", 0x9E2A3F, 208, 128);
        Place(canvas, new VectorPath
        {
            Data = Geometry.Parse("M0,0 H23 V12 C23,22 15,26 11.5,28 C8,26 0,22 0,12 Z"),
            Fill = Paint(0xE9D9B4, 153), Stroke = Paint(0x8C6A3A)
        }, 180, 15);
        Place(canvas, new Rectangle
        {
            Width = 40, Height = 30, RadiusX = 4.8, RadiusY = 4.8,
            Fill = new LinearGradientBrush(Ink(0xF5D27A), Ink(0xC9A23A), 45),
            Stroke = Paint(0x8A6A1E, 128)
        }, 342, 109);
        Place(canvas, new VectorPath
        {
            Data = Geometry.Parse("M13,0 V30 M27,0 V30 M0,10 H13 M0,20 H13 M27,10 H40 M27,20 H40 M13,15 H27"),
            Stroke = Paint(0x8A6A1E, 128)
        }, 342, 109);
        Place(canvas, new Rectangle { Width = 80, Height = 133, RadiusX = 8, RadiusY = 8,
            Fill = new LinearGradientBrush(Ink(0xD9DCE3), Ink(0xBFC4CF), 90) }, 18, 74);
        Place(canvas, new Ellipse { Width = 37, Height = 37, Fill = Paint(0x8E95A3) }, 39.5, 101);
        Place(canvas, new VectorPath { Data = Geometry.Parse("M3,99 C5,79 22,70 40,70 C58,70 75,79 77,99 Z"),
            Fill = Paint(0x8E95A3) }, 18, 74);

        void Field(string caption, string? value, double x, double y, double width)
        {
            Place(canvas, Label(Ui.Translate(caption), 10.5, 0x454B5A, width), x, y);
            if (value == null)
                Place(canvas, new Rectangle { Width = width * 0.72, Height = 11, RadiusX = 2, RadiusY = 2,
                    Fill = Paint(0xD3D7E0) }, x, y + 19);
            else
                Place(canvas, Label(Display(value).ToUpper(CultureInfo.GetCultureInfo("ro-RO")),
                    18.4, 0x1E2230, width, true), x, y + 13);
        }
        Field("Nume", details?.Surname, 112, 74, 216);
        Field("Prenume", details?.GivenNames, 112, 116, 216);
        Field("Valabil până la", details?.NotAfter.ToString("dd MM yyyy", CultureInfo.InvariantCulture), 112, 158, 132);
        Field("Emitent", details?.IssuerName, 264, 158, 118);
        var dotColor = saved ? 0x59657D : invalid ? 0xB3261E : busy ? 0x2563EB : details == null ? 0xD97706 : 0x15803D;
        Place(canvas, new Ellipse { Width = 10, Height = 10, Fill = Paint(dotColor) }, 112, 213);
        // Up to three quarters of the way across: the options button is in the corner.
        Place(canvas, new Viewbox { MaxWidth = 196, StretchDirection = StretchDirection.DownOnly,
            Child = Label(status, 14, invalid ? 0xB3261E : 0x1E2230, 270, true) }, 128, 208);
        return canvas;
    }

    private static void Guilloche(Canvas canvas, string? sha1)
    {
        // The certificate thumbprint gives the physical card a stable ±20° tint.
        var offset = sha1 != null && byte.TryParse(sha1.Substring(0, 2), NumberStyles.HexNumber,
            CultureInfo.InvariantCulture, out var first) ? first / 255.0 * 40 - 20 : 0;
        Brush Shift(int rgb)
        {
            var color = Ink(rgb);
            var max = Math.Max(color.R, color.B);
            var min = Math.Min(color.R, color.G);
            var range = max - min;
            var hue = (max == color.R ? 6 + (double)(color.G - color.B) / range
                : 4 + (double)(color.R - color.G) / range) + offset / 60;
            byte Component(int step) => (byte)Math.Round(min + range *
                Math.Max(0, Math.Min(1, Math.Abs((hue + step) % 6 - 3) - 1)));
            return new SolidColorBrush(Color.FromRgb(Component(0), Component(4), Component(2)));
        }
        var rose = Shift(0xC6A3BC);
        var blue = Shift(0xA7B6DA);
        for (var i = 0; i < 12; i++)
        {
            var line = new Polyline { Stroke = i % 2 == 0 ? rose : blue, StrokeThickness = 0.8, Opacity = 0.35 };
            for (double x = 0; x <= W; x += 2.5)
                line.Points.Add(new Point(x, H * ((i + 0.5) / 12 + 0.04 * Math.Sin(2 * Math.PI * x / (0.55 * W) + i * 0.35))));
            canvas.Children.Add(line);
        }
        for (var i = 0; i < 8; i++)
            Place(canvas, new Ellipse
            {
                Width = 176, Height = 56, Stroke = Paint(0xC9B48A), StrokeThickness = 0.8, Opacity = 0.25,
                RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new RotateTransform(22.5 * i)
            }, 224, 125);
    }

    /// <summary>Also a token in a paired phone: the family then comes from the phone, not from a reader here.</summary>
    internal static Canvas TokenFace(TokenFamily family, LegacyCertificate? card, string status, bool invalid, bool busy, int identities)
    {
        const int secondary = 0xE2ECFF, white = 0xFFFFFF;
        var canvas = Surface(true);
        var stroke = new LinearGradientBrush(Ink(white, 0), Ink(white, 50), new Point(0, 1), new Point(1, 0));
        for (var i = 0; i < 17; i++)
        {
            var radius = 42 + i * 9;
            Place(canvas, new Ellipse { Width = 2 * radius, Height = 2 * radius, Stroke = stroke, StrokeThickness = 0.7 },
                356 - radius, 32 - radius);
        }
        (string brand, string product, string? resource) = family switch
        {
            TokenFamily.EPass2003 => ("FEITIAN", "ePass2003", "CardArt.EPass2003.png"),
            TokenFamily.IdPrime or TokenFamily.SafeNetJava => ("THALES", "SafeNet eToken", "CardArt.SafeNet.png"),
            TokenFamily.CryptoMate64 => ("ACS", "CryptoMate64", null),
            _ => throw new InvalidOperationException()
        };
        Place(canvas, Label(brand, 13, secondary, 190, true), 22, 24);
        Place(canvas, Label(product, 25, white, 196, true), 22, 42);
        using var resourceStream = resource == null ? null : typeof(CardWalletView).Assembly.GetManifestResourceStream(resource);
        if (resourceStream != null)
        {
            var picture = new BitmapImage();
            picture.BeginInit();
            picture.CacheOption = BitmapCacheOption.OnLoad;
            picture.StreamSource = resourceStream;
            picture.EndInit();
            picture.Freeze();
            var art = new Image
            {
                Source = picture, Width = 132, Height = 52, Stretch = Stretch.Uniform,
                RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new RotateTransform(-10)
            };
            // The picture is 600 pixels wide: WPF's default filter skips pixels at this size and leaves jagged edges.
            RenderOptions.SetBitmapScalingMode(art, BitmapScalingMode.HighQuality);
            Place(canvas, art, 246, 25);
        }
        else Place(canvas, Ui.Icon("usb", 48, Brushes.White), 310, 26);

        if (card == null)
        {
            var count = Label($"{Ui.Translate("Certificate de semnare")}\u00A0({identities})", 21, white, 356, true);
            count.TextWrapping = TextWrapping.Wrap;
            count.MaxHeight = 60;
            Place(canvas, count, 22, 108);
        }
        else
        {
            var name = Label(Display(card.Holder), 24, white, 356, true);
            name.TextWrapping = TextWrapping.Wrap;
            name.MaxHeight = 66;
            name.ToolTip = Display(card.SigningHolder);
            var issuer = Label($"{Ui.Translate("Emitent")}  {Display(card.Issuer)}", 14, secondary, 356);
            issuer.ToolTip = Display(card.Issuer);
            issuer.Margin = new Thickness(0, 4, 0, 0);
            var group = new StackPanel { Children = { name } };
            if (card.OrganizationName is { Length: > 0 } organization)
            {
                name.LineHeight = 28;
                name.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
                name.MaxHeight = 56;
                var company = Label(Display(organization), 14, white, 356, true);
                company.LineHeight = company.MaxHeight = 18;
                company.Margin = new Thickness(0, 2, 0, 0);
                company.ToolTip = Display(organization);
                group.Children.Add(company);
            }
            group.Children.Add(issuer);
            FrameworkElement content = group;
            if (card.OrganizationName is { Length: > 0 })
            {
                group.Width = 356;
                content = new Viewbox { Child = group, MaxWidth = 356, MaxHeight = 88,
                    Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly };
            }
            content.Measure(new Size(356, double.PositiveInfinity));
            Place(canvas, content, 22, 139 - content.DesiredSize.Height / 2);
        }
        Place(canvas, new Rectangle { Width = 356, Height = 1, Fill = Paint(white, 56) }, 22, H - 61);
        var dot = invalid ? 0xFFACAC : busy || card == null ? 0xFFD16B : 0x65EDBE;
        Place(canvas, new Ellipse { Width = 9, Height = 9, Fill = Paint(dot) }, 22, H - 47);
        Place(canvas, Label(status, 14, white, 285, true), 39, H - 52);
        if (card != null)
        {
            var date = card.NotAfter.ToString("dd MM yyyy", CultureInfo.InvariantCulture);
            Place(canvas, Label($"{Ui.Translate("Valabil până la")} {date}", 14, secondary, 304), 22, H - 29);
        }
        return canvas;
    }
}
