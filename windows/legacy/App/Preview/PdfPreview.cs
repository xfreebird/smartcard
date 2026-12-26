using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using MoldSign.Core;

namespace MoldSign.Legacy;

/// <summary>One rendered page at a time. Stamp uses displayed CropBox fractions from top left.
/// Only user edits raise StampChanged. Confirm placement only while IsReady is true.</summary>
internal sealed class PdfPreview : Grid
{
    private readonly byte[] _pdf;
    private readonly Grid _viewport = new() { MinHeight = 150, ClipToBounds = true, Background = Ui.Pane };
    private readonly Canvas _page = new()
    {
        Focusable = true, HorizontalAlignment = HorizontalAlignment.Center,
        VerticalAlignment = VerticalAlignment.Center, Background = Brushes.White
    };
    private readonly Image _image = new() { Stretch = Stretch.Fill, IsHitTestVisible = false };
    private readonly Border _overlay = new()
    {
        BorderBrush = Ui.Brand, BorderThickness = new Thickness(1), Cursor = Cursors.SizeAll,
        Background = new SolidColorBrush(Color.FromArgb(38, 35, 80, 216)), ClipToBounds = true
    };
    private readonly Viewbox _art = new() { Stretch = Stretch.Uniform, IsHitTestVisible = false };
    private readonly FrameworkElement _sample = Ui.Text("Semnătură digitală\neSemnBun", 16, Brushes.DarkBlue, true);
    private readonly Ellipse[] _handles = new Ellipse[4];
    private readonly TextBlock _status = Ui.Text("", 14, Ui.Muted);
    private readonly TextBlock _counter = Ui.Text("", 13, Ui.Muted, true);
    private readonly Button _previous, _next;
    private int _index, _generation, _corner;
    private Point _anchor;
    private PdfStampRect _original;
    private Rect? _stamp;

    internal event EventHandler? StateChanged;
    internal event EventHandler? StampChanged;
    internal bool IsReady { get; private set; }
    internal bool IsLoading { get; private set; }
    internal int PageCount { get; private set; }
    internal double PageWidth { get; private set; }
    internal double PageHeight { get; private set; }

    internal int PageIndex
    {
        get => _index;
        set
        {
            if (value < 0 || (PageCount > 0 && value >= PageCount))
                throw new ArgumentOutOfRangeException(nameof(value));
            if (value == _index) return;
            _index = value;
            // Keep navigation synchronous. The worker owns its failure state and ignores stale pages.
            if (IsLoaded) _ = LoadPageAsync();
        }
    }

    internal Rect? Stamp
    {
        get => _stamp;
        set
        {
            if (value is Rect r && !(r.X >= 0 && r.Y >= 0 && r.Width > 0 && r.Height > 0 &&
                                     r.Right <= 1.000001 && r.Bottom <= 1.000001))
                throw new ArgumentOutOfRangeException(nameof(value));
            _stamp = value;
            LayoutStamp();
        }
    }

    internal FrameworkElement? StampContent
    {
        get => _art.Child == _sample ? null : _art.Child as FrameworkElement;
        set => _art.Child = value ?? _sample;
    }

    internal PdfPreview(byte[] pdf)
    {
        _pdf = pdf;
        RowDefinitions.Add(new RowDefinition());
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Children.Add(_viewport);
        _status.Margin = new Thickness(14);
        _status.TextAlignment = TextAlignment.Center;
        _viewport.Children.Add(_status);
        _viewport.Children.Add(_page);
        _page.Children.Add(_image);
        _page.Children.Add(_overlay);
        _overlay.Child = _art;
        _art.Child = _sample;
        AutomationProperties.SetName(_page, Ui.Translate("Previzualizare") + " PDF");
        for (int i = 0; i < _handles.Length; i++)
        {
            var handle = new Ellipse
            {
                Tag = i, Width = 12, Height = 12, Fill = Ui.Brand, Stroke = Ui.OnBrand, StrokeThickness = 1.5,
                Cursor = i is 0 or 3 ? Cursors.SizeNWSE : Cursors.SizeNESW
            };
            _handles[i] = handle;
            _page.Children.Add(handle);
        }

        _previous = Ui.IconButton("previous", "Pagina precedentă", () => PageIndex--);
        _next = Ui.IconButton("next", "Pagina următoare", () => PageIndex++);
        _counter.Margin = new Thickness(12, 0, 12, 0);
        var navigation = new StackPanel
        {
            HorizontalAlignment = HorizontalAlignment.Center, Orientation = Orientation.Horizontal,
            Margin = new Thickness(0, 6, 0, 0), Children = { _previous, _counter, _next }
        };
        SetRow(navigation, 1);
        Children.Add(navigation);
        _viewport.SizeChanged += (_, _) => LayoutPage();
        _page.MouseLeftButtonDown += BeginDrag;
        _page.MouseMove += Drag;
        _page.MouseLeftButtonUp += (_, _) => _page.ReleaseMouseCapture();
        _page.KeyDown += OnPageKey;
        Loaded += async (_, _) => await LoadPageAsync();
        Unloaded += (_, _) =>
        {
            _generation++;
            IsReady = IsLoading = false;
            _image.Source = null;
            _page.ReleaseMouseCapture();
        };
        UpdateControls();
    }

    private async Task LoadPageAsync()
    {
        int generation = ++_generation, index = _index;
        IsReady = false;
        IsLoading = true;
        _page.ReleaseMouseCapture();
        _image.Source = null;
        PageWidth = PageHeight = 0;
        UpdateControls();
        StateChanged?.Invoke(this, EventArgs.Empty);
        try
        {
            var result = await Task.Run(() => PdfRenderer.Render(_pdf, index));
            if (generation != _generation) return;
            PageCount = result.PageCount;
            PageWidth = result.Width;
            PageHeight = result.Height;
            _image.Source = result.Image;
            IsReady = true;
        }
        catch (InvalidOperationException)
        {
            if (generation != _generation) return;
            // Do not reuse an earlier page or imply that a stamp has been placed.
            IsReady = false;
        }
        IsLoading = false;
        UpdateControls();
        StateChanged?.Invoke(this, EventArgs.Empty);
    }

    private void UpdateControls()
    {
        _page.Visibility = IsReady ? Visibility.Visible : Visibility.Collapsed;
        _status.Visibility = IsReady ? Visibility.Collapsed : Visibility.Visible;
        _status.Text = IsLoading ? Ui.Translate("Previzualizare") + "…" :
            Ui.Translate("Previzualizarea PDF nu este disponibilă.");
        _status.Foreground = IsLoading ? Ui.Muted : Ui.Danger;
        _previous.IsEnabled = !IsLoading && PageCount > 0 && _index > 0;
        _next.IsEnabled = !IsLoading && _index + 1 < PageCount;
        _counter.Text = PageCount > 0 ?
            string.Format(Ui.Translate("Pagina {0} din {1}"), _index + 1, PageCount) : "—";
        LayoutPage();
    }

    private void LayoutPage()
    {
        if (!IsReady) return;
        double scale = Math.Min((_viewport.ActualWidth - 20) / PageWidth, (_viewport.ActualHeight - 20) / PageHeight);
        if (scale <= 0) return;
        _page.Width = _image.Width = PageWidth * scale;
        _page.Height = _image.Height = PageHeight * scale;
        LayoutStamp();
    }

    private void LayoutStamp()
    {
        var visible = IsReady && Stamp.HasValue ? Visibility.Visible : Visibility.Collapsed;
        _overlay.Visibility = visible;
        foreach (var handle in _handles) handle.Visibility = visible;
        if (visible != Visibility.Visible || Stamp is not Rect r) return;
        Canvas.SetLeft(_overlay, r.X * _page.Width);
        Canvas.SetTop(_overlay, r.Y * _page.Height);
        _overlay.Width = r.Width * _page.Width;
        _overlay.Height = r.Height * _page.Height;
        for (int i = 0; i < _handles.Length; i++)
        {
            Canvas.SetLeft(_handles[i], (i % 2 == 0 ? r.Left : r.Right) * _page.Width - 6);
            Canvas.SetTop(_handles[i], (i < 2 ? r.Top : r.Bottom) * _page.Height - 6);
        }
    }

    private void BeginDrag(object sender, MouseButtonEventArgs e)
    {
        _page.Focus();
        if (!IsReady || Stamp is not Rect r) return;
        _anchor = e.GetPosition(_page);
        _corner = e.OriginalSource is Ellipse { Tag: int corner } ? corner : -1;
        _original = new PdfStampRect(r.X, r.Y, r.Width, r.Height);
        if (_corner < 0 && e.OriginalSource != _overlay)
        {
            _original = _original.Moved(_anchor.X / _page.Width - r.Width / 2,
                _anchor.Y / _page.Height - r.Height / 2);
            Move(_original);
        }
        _page.CaptureMouse();
        e.Handled = true;
    }

    private void Drag(object sender, MouseEventArgs e)
    {
        if (!_page.IsMouseCaptured || !IsReady || Stamp is null) return;
        if (e.LeftButton != MouseButtonState.Pressed) { _page.ReleaseMouseCapture(); return; }
        var delta = e.GetPosition(_page) - _anchor;
        double dx = delta.X / _page.Width, dy = delta.Y / _page.Height;
        Move(_corner < 0 ? _original.Moved(_original.X + dx, _original.Y + dy) :
            _original.Resized(_corner, dx, dy));
    }

    private void OnPageKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.PageUp && _previous.IsEnabled) { PageIndex--; e.Handled = true; return; }
        if (e.Key == Key.PageDown && _next.IsEnabled) { PageIndex++; e.Handled = true; return; }
        if (!IsReady || Stamp is not Rect r) return;
        double dx = e.Key == Key.Left ? -.01 : e.Key == Key.Right ? .01 : 0;
        double dy = e.Key == Key.Up ? -.01 : e.Key == Key.Down ? .01 : 0;
        if (dx == 0 && dy == 0) return;
        var original = new PdfStampRect(r.X, r.Y, r.Width, r.Height);
        Move(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift) ? original.Resized(3, dx, dy) :
            original.Moved(r.X + dx, r.Y + dy));
        e.Handled = true;
    }

    private void Move(PdfStampRect position)
    {
        var updated = new Rect(position.X, position.Y, position.Width, position.Height);
        if (Stamp == updated) return;
        Stamp = updated;
        StampChanged?.Invoke(this, EventArgs.Empty);
    }
}
