using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.System;
using Windows.UI;

namespace MoldSign.App.Controls;

/// <summary>Horizontal, keyboard-accessible carousel for reader cards and the Sign page's saved faces.</summary>
public sealed partial class CardWallet : UserControl
{
    public const double CompactMaxWidth = 480;
    public const double LargeMaxWidth = 560;
    private const double Pad = CardWalletLayout.Pad;
    private readonly ScrollViewer _scroller = new()
    {
        HorizontalScrollMode = ScrollMode.Enabled,
        HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
        VerticalScrollMode = ScrollMode.Disabled,
        VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        HorizontalSnapPointsType = SnapPointsType.None,
        IsVerticalScrollChainingEnabled = true,
        HorizontalSnapPointsAlignment = SnapPointsAlignment.Center,
    };
    private readonly StackPanel _cards = new() { Orientation = Orientation.Horizontal, Spacing = 0 };
    private readonly StackPanel _navigation = new() { Orientation = Orientation.Horizontal, Spacing = 2, Margin = new Thickness(0, 4, 0, 4), HorizontalAlignment = HorizontalAlignment.Center };
    private readonly Grid _viewport = new() { HorizontalAlignment = HorizontalAlignment.Stretch,
        Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
    private readonly Button _certificatePicker = new()
    {
        HorizontalAlignment = HorizontalAlignment.Center, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        Height = CardWalletLayout.PickerHeight, Margin = new Thickness(0, CardWalletLayout.PickerMargin, 0, 0), Padding = new Thickness(12, 0, 12, 0),
        CornerRadius = new CornerRadius(9), Visibility = Visibility.Collapsed,
    };
    // The certificate picker, or what the page shows in its place.
    private readonly Grid _below = new();
    private readonly Button _previous;
    private readonly Button _next;
    private double _width;
    private double _pageWidth;
    private bool _rendering;
    private bool _alignSelection;
    private bool _pointerOverCard;
    private MenuFlyout? _tokenMenu;

    public CardWallet()
    {
        HorizontalAlignment = HorizontalAlignment.Stretch;
        var panel = new StackPanel { Spacing = 4 };
        _scroller.Content = _cards;
        AutomationProperties.SetAutomationId(_scroller, "CardCarouselViewport");
        _previous = CreateArrow("\uE76B", "Wallet_Previous", "CardPrevious", HorizontalAlignment.Left);
        _next = CreateArrow("\uE76C", "Wallet_Next", "CardNext", HorizontalAlignment.Right);
        _previous.Click += (_, _) => Step(-1);
        _next.Click += (_, _) => Step(1);
        _viewport.Children.Add(_scroller);
        _viewport.Children.Add(_previous);
        _viewport.Children.Add(_next);
        _viewport.AddHandler(PointerEnteredEvent, new PointerEventHandler((_, _) => { _pointerOverCard = true; UpdateArrows(); }), true);
        _viewport.AddHandler(PointerMovedEvent, new PointerEventHandler((_, _) => { if (!_pointerOverCard) { _pointerOverCard = true; UpdateArrows(); } }), true);
        _viewport.AddHandler(PointerExitedEvent, new PointerEventHandler((_, _) => { _pointerOverCard = false; UpdateArrows(); }), true);
        panel.Children.Add(_viewport);
        panel.Children.Add(_navigation);
        AutomationProperties.SetAutomationId(_certificatePicker, "WalletCertificate");
        _below.Children.Add(_certificatePicker);
        panel.Children.Add(_below);
        Content = panel;
        _scroller.ViewChanged += (_, e) =>
        {
            if (e.IsIntermediate || _rendering || _width <= 0 || _alignSelection) return;
            var cards = Wallet.Items.Where(c => c.IsCard).ToList();
            if (cards.Count < 2) return;
            var index = Math.Clamp((int)Math.Round(_scroller.HorizontalOffset / _pageWidth), 0, cards.Count - 1);
            Select(cards[index]);
            AlignSelection();
        };
        // Route before the native horizontal ScrollViewer handles the wheel, so selection cannot change.
        _cards.AddHandler(PointerWheelChangedEvent, new PointerEventHandler((_, e) =>
        {
            if (RouteVerticalWheel(e)) e.Handled = true;
        }), handledEventsToo: true);
        _scroller.SizeChanged += (_, _) => AlignSelection();
        PreviewKeyDown += (_, e) =>
        {
            if (!ShowNeighbours || e.Key is not (VirtualKey.Left or VirtualKey.Right)) return;
            e.Handled = true;
            Step(e.Key == VirtualKey.Left ? -1 : 1);
            // A selection replaces the old card buttons. Keep focus on the carousel for the next key.
            if (_navigation.Children.ElementAtOrDefault(Wallet.SelectedIndex) is Button dot)
                dot.Focus(FocusState.Keyboard);
        };
        Loaded += (_, _) => Render();
    }

    public static readonly DependencyProperty WalletProperty = DependencyProperty.Register(
        nameof(Wallet), typeof(CardWalletContent), typeof(CardWallet),
        new PropertyMetadata(CardWalletContent.Empty, (sender, _) =>
        {
            var control = (CardWallet)sender;
            control.InvalidateMeasure();
            control.Render();
        }));

    public CardWalletContent Wallet
    {
        get => (CardWalletContent)GetValue(WalletProperty);
        set => SetValue(WalletProperty, value);
    }
    public event EventHandler<string>? CardSelected;
    public event EventHandler<int>? PageSelected;
    /// <summary>
    /// Sign: the neighbouring pages show, and the wallet takes the same height for a card, a token, a saved card or none,
    /// so that nothing under it moves when a card comes, leaves or is swiped to.
    /// </summary>
    public bool ShowNeighbours { get; set; }

    /// <summary>The page's own row, in the place of the certificate picker.</summary>
    public UIElement? Accessory
    {
        get => _below.Children.Count > 1 ? _below.Children[1] : null;
        set
        {
            while (_below.Children.Count > 1) _below.Children.RemoveAt(1);
            if (value is not null) _below.Children.Add(value);
        }
    }
    public bool IsCompact { get; set; } = true;
    // Kept for existing tray sizing: the carousel never expands vertically.
    public double MaxExpandedHeight { get; set; } = double.PositiveInfinity;
    public bool IsExpanded => false;
    public bool IsSelectionCentered => Wallet.CardCount < 2 || Math.Abs(_scroller.HorizontalOffset - TargetOffset) < 1;
    private double TargetOffset => Math.Max(0, Wallet.SelectedIndex) * _pageWidth;
    public double CollapsedHeight => _width / IdCardFace.AspectRatio + 2 * Pad +
        (Wallet.CardCount > 1 ? 34 : 0) + (Wallet.Certificates.Count > 1 ? CardWalletLayout.PickerHeight + CardWalletLayout.PickerMargin + 4 : 0);
    public double ExpandedExtraHeight => 0;
    public event EventHandler? ExpandedChanged;
    public event EventHandler? CardActivated;
    /// <summary>The Sign page supplies its identity-bound actions. Other surfaces use the shared token menu.</summary>
    internal Func<MenuFlyout?>? TokenOptionsFactory { get; set; }
    /// <summary>The menu of an ID card, on its face as a token's. Only the Sign page has one.</summary>
    internal Func<MenuFlyout?>? IdentityOptionsFactory { get; set; }
    public void Collapse() { }

    protected override Size MeasureOverride(Size availableSize)
    {
        var fallback = IsCompact ? CompactMaxWidth : LargeMaxWidth;
        var outer = double.IsInfinity(availableSize.Width) ? fallback : Math.Max(1, availableSize.Width);
        // Only Sign reveals the neighbouring pages. Equal end insets keep even the first and last centered.
        var peek = ShowNeighbours && Wallet.CardCount > 1;
        var width = CardWalletLayout.FaceWidth(outer, IsCompact, ShowNeighbours, Wallet.CardCount,
            Wallet.Items.Any(item => item.IsSelected && item.Token is not null));
        var page = peek ? Math.Min(outer, width + 2 * Pad + 6) : outer;
        var inset = (outer - page) / 2;
        _cards.Padding = new Thickness(inset, 0, inset, 0);
        if (Math.Abs(width - _width) > 0.5 || Math.Abs(page - _pageWidth) > 0.5)
        {
            _width = width;
            _pageWidth = page;
            DispatcherQueue.TryEnqueue(Render);
        }
        _scroller.Width = outer;
        _viewport.Width = outer;
        return base.MeasureOverride(new Size(outer, availableSize.Height));
    }

    private void Render()
    {
        if (_width <= 0) return;
        _rendering = true;
        _tokenMenu?.Hide();
        _tokenMenu = null;
        AutomationProperties.SetName(_previous, Wallet.PreviousLabel);
        AutomationProperties.SetName(_next, Wallet.NextLabel);
        ToolTipService.SetToolTip(_previous, Wallet.PreviousLabel);
        ToolTipService.SetToolTip(_next, Wallet.NextLabel);
        var items = Wallet.Items.ToList();
        _navigation.Visibility = ShowNeighbours || Wallet.CardCount > 1 ? Visibility.Visible : Visibility.Collapsed;
        _navigation.MinHeight = CardWalletLayout.DotsHeight;
        _below.Height = ShowNeighbours ? CardWalletLayout.PickerHeight + CardWalletLayout.PickerMargin : double.NaN;
        var focus = FocusToKeep();
        var oldDots = _navigation.Children.ToList();
        for (var index = 0; index < Wallet.CardCount; index++)
        {
            var dot = new Microsoft.UI.Xaml.Shapes.Ellipse
            {
                Width = 7, Height = 7,
                Fill = ControlTheme.Brush("SystemControlHighlightAccentBrush"),
                Opacity = index == Wallet.SelectedIndex ? 1 : 0.3,
            };
            AutomationProperties.SetAccessibilityView(dot, AccessibilityView.Raw);
            var cardIndex = index;
            var button = new Button
            {
                Width = 22, Height = 22, MinWidth = 0, MinHeight = 0, Padding = new Thickness(0),
                IsEnabled = !Wallet.IsBusy,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderThickness = new Thickness(0), Content = dot,
                HorizontalContentAlignment = HorizontalAlignment.Center,
                VerticalContentAlignment = VerticalAlignment.Center,
            };
            var card = items[cardIndex];
            AutomationProperties.SetName(button, card.AccessibilityLabel);
            AutomationProperties.SetAutomationId(button, $"CardPage{cardIndex + 1}");
            AutomationProperties.SetItemStatus(button, card.IsSelected ? Wallet.SelectedLabel : "");
            button.Click += (_, _) => Select(card);
            _navigation.Children.Add(button);
        }
        // The new dot takes the focus before what held it is gone: Windows would hand it to the next control of the page
        // and scroll there.
        if (focus != FocusState.Unfocused && _navigation.Children.ElementAtOrDefault(oldDots.Count + Wallet.SelectedIndex) is Button kept)
            kept.Focus(focus);
        foreach (var old in oldDots) _navigation.Children.Remove(old);
        _cards.Children.Clear();
        foreach (var entry in items)
        {
            var identityMenu = entry is { IsCard: true, Token: null, IsSelected: true } && IdentityOptionsFactory is not null;
            // The status line on the face ends before the button in its corner.
            var item = identityMenu ? entry with { DisclosureWidth = 44 } : entry;
            if (!item.IsCard)
            {
                // Reader instructions are a static dotted rectangle, not another button/group box.
                var empty = new IdCardFace(item, _width) { Margin = new Thickness(Pad), HorizontalAlignment = HorizontalAlignment.Center };
                _cards.Children.Add(new Grid
                {
                    Width = _pageWidth, Height = _width / IdCardFace.AspectRatio + 2 * Pad,
                    Children = { empty },
                });
                continue;
            }
            var button = new Button
            {
                Width = _width + 2 * Pad,
                HorizontalAlignment = HorizontalAlignment.Center,
                Height = _width / IdCardFace.AspectRatio + 2 * Pad,
                Padding = new Thickness(item.IsSelected && Wallet.CardCount > 1 && !ShowNeighbours ? Pad - 2 : Pad),
                Opacity = item.IsSelected || Wallet.CardCount < 2 ? 1 : ShowNeighbours ? 0.45 : 0.65,
                RenderTransformOrigin = new Point(0.5, 0.5),
                RenderTransform = new ScaleTransform { ScaleX = item.IsSelected ? 1 : 0.94, ScaleY = item.IsSelected ? 1 : 0.94 },
                BorderThickness = new Thickness(item.IsSelected && Wallet.CardCount > 1 && !ShowNeighbours ? 2 : 0),
                BorderBrush = ControlTheme.Brush("SystemControlHighlightAccentBrush"),
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                HorizontalContentAlignment = HorizontalAlignment.Center,
                VerticalContentAlignment = VerticalAlignment.Center,
                Content = item.Token is { } token ? new UsbTokenFace(item, token, _width) : new IdCardFace(item, _width),
            };
            AutomationProperties.SetAutomationId(button, $"WalletCard{items.IndexOf(entry) + 1}");
            AutomationProperties.SetItemStatus(button, item.Token is not null ? item.StatusText : item.IsSelected ? Wallet.SelectedLabel : "");
            if (item.Token is not null) ToolTipService.SetToolTip(button, item.Reader);
            AutomationProperties.SetName(button, item.AccessibilityLabel);
            button.Click += (_, _) =>
            {
                if (item.IsSelected || !item.IsCard) CardActivated?.Invoke(this, EventArgs.Empty);
                else Select(item);
            };
            var page = new Grid { Width = _pageWidth, Children = { button } };
            if (item.Token is not null && item.IsSelected || identityMenu)
            {
                // A sibling of the wallet button, never a nested interactive element. The footer reserves its space.
                var options = new Button
                {
                    Content = new FontIcon { Glyph = "\uE712", FontSize = 17 }, Width = 36, Height = 36,
                    HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
                    Margin = new Thickness(0, 0, (_pageWidth - _width) / 2 + _width * 0.035, Pad + _width * 0.035),
                    Padding = new Thickness(0), CornerRadius = new CornerRadius(18),
                    Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                    Background = new SolidColorBrush(identityMenu ? Color.FromArgb(230, 40, 58, 140) : Color.FromArgb(64, 0, 0, 0)),
                    IsEnabled = item.Tone != CardStatusTone.Busy && (identityMenu || item.Token?.Holder is not null),
                };
                options.Resources["ButtonBackgroundPointerOver"] = new SolidColorBrush(Color.FromArgb(220, 20, 39, 81));
                options.Resources["ButtonBackgroundPressed"] = new SolidColorBrush(Color.FromArgb(240, 20, 39, 81));
                options.Resources["ButtonForegroundPointerOver"] = new SolidColorBrush(Microsoft.UI.Colors.White);
                options.Resources["ButtonForegroundPressed"] = new SolidColorBrush(Microsoft.UI.Colors.White);
                var optionsName = Services.Loc.Get(identityMenu ? "card_actions" : "token_options");
                AutomationProperties.SetAutomationId(options, identityMenu ? "SignCardOptions" : "TokenFaceOptions");
                AutomationProperties.SetName(options, optionsName);
                ToolTipService.SetToolTip(options, optionsName);
                options.Click += (_, _) =>
                {
                    // Re-resolve the live menu on activation. Wallet refreshes and swipes cannot reuse an old one.
                    if (!Wallet.Items.Any(live => ReferenceEquals(live, entry) && live.IsSelected)) return;
                    var menu = identityMenu ? IdentityOptionsFactory?.Invoke() : TokenOptionsFactory is { } custom ? custom()
                        : Services.TokenFaceMenu.Create(item.Reader, Services.TokenPinActions.RunOnMainWindow);
                    _tokenMenu = menu;
                    menu?.ShowAt(options);
                };
                page.Children.Add(options);
            }
            _cards.Children.Add(page);
        }
        UpdateArrows();
        UpdateCertificatePicker();
        _rendering = false;
        _alignSelection = true;
        DispatcherQueue.TryEnqueue(AlignSelection);
        ExpandedChanged?.Invoke(this, EventArgs.Empty);
    }

    private void UpdateCertificatePicker()
    {
        _certificatePicker.Flyout?.Hide();
        _certificatePicker.Flyout = null;
        _certificatePicker.Visibility = Wallet.Certificates.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
        if (Wallet.Certificates.Count < 2) return;

        var menu = new MenuFlyout();
        var selected = Wallet.Certificates.SingleOrDefault(choice => choice.Selected);
        foreach (var choice in Wallet.Certificates)
        {
            var item = new RadioMenuFlyoutItem { Text = choice.Label, IsChecked = choice.Selected };
            AutomationProperties.SetAutomationId(item, $"WalletCertificate{menu.Items.Count + 1}");
            ToolTipService.SetToolTip(item, $"{choice.Label}\n{choice.FullFingerprint}");
            item.Click += (_, _) => { if (!Wallet.IsBusy) choice.Select(); };
            menu.Items.Add(item);
        }
        _certificatePicker.IsEnabled = !Wallet.IsBusy;
        _certificatePicker.Width = _width;
        _certificatePicker.Content = PickerContent(selected?.Fingerprint ?? Wallet.CertificatePrompt, selected is not null);
        AutomationProperties.SetName(_certificatePicker, selected?.Label ?? Wallet.CertificatePrompt);
        ToolTipService.SetToolTip(_certificatePicker, selected is null ? Wallet.CertificatePrompt : selected.FullFingerprint);
        _certificatePicker.Flyout = menu;
    }

    private static Grid PickerContent(string title, bool selected)
    {
        var row = new Grid { ColumnSpacing = 9, VerticalAlignment = VerticalAlignment.Center };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var accent = ControlTheme.Brush("SystemControlHighlightAccentBrush");
        row.Children.Add(new Border
        {
            Width = 16, Height = 16, VerticalAlignment = VerticalAlignment.Center, CornerRadius = new CornerRadius(8),
            BorderBrush = accent, BorderThickness = new Thickness(1.5),
            Child = new FontIcon { Glyph = "\uE73E", FontSize = 10, Foreground = accent },
        });
        // Both lines of the fingerprint keep every digit; a narrow tray scales them down together.
        var caption = new TextBlock { Text = title, TextWrapping = TextWrapping.NoWrap, FontSize = selected ? 12 : 14 };
        if (selected) caption.FontFamily = new FontFamily("Consolas");
        var fitted = new Viewbox
        {
            Child = caption, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly,
            HorizontalAlignment = HorizontalAlignment.Left,
        };
        Grid.SetColumn(fitted, 1);
        row.Children.Add(fitted);
        var arrows = new StackPanel
        {
            VerticalAlignment = VerticalAlignment.Center, Opacity = 0.7,
            Children = { new FontIcon { Glyph = "\uE70E", FontSize = 9 }, new FontIcon { Glyph = "\uE70D", FontSize = 9 } },
        };
        Grid.SetColumn(arrows, 2);
        row.Children.Add(arrows);
        return row;
    }

    /// <summary>How the focus is held by something this render takes away: a card, its menu, a dot or an arrow at the end.</summary>
    private FocusState FocusToKeep()
    {
        if (XamlRoot is null || FocusManager.GetFocusedElement(XamlRoot) is not Control focused) return FocusState.Unfocused;
        if (ReferenceEquals(focused, _previous) && Wallet.SelectedIndex > 0 ||
            ReferenceEquals(focused, _next) && Wallet.SelectedIndex < Wallet.CardCount - 1) return FocusState.Unfocused;
        for (DependencyObject? node = focused; node is not null; node = VisualTreeHelper.GetParent(node))
            if (ReferenceEquals(node, _cards) || ReferenceEquals(node, _navigation) ||
                ReferenceEquals(node, _previous) || ReferenceEquals(node, _next)) return focused.FocusState;
        return FocusState.Unfocused;
    }

    private void AlignSelection()
    {
        if (Math.Abs(_scroller.HorizontalOffset - TargetOffset) > 0.5)
            _scroller.ChangeView(TargetOffset, null, null, disableAnimation: true);
        _alignSelection = false;
    }

    private static Button CreateArrow(string glyph, string labelKey, string automationId, HorizontalAlignment alignment)
    {
        var button = new Button
        {
            Width = 32, Height = 32, MinWidth = 0, MinHeight = 0, Padding = new Thickness(0),
            Margin = new Thickness(10, 0, 10, 0), CornerRadius = new CornerRadius(16),
            Background = new SolidColorBrush(Color.FromArgb(230, 255, 255, 255)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(100, 30, 30, 30)),
            BorderThickness = new Thickness(1),
            Foreground = new SolidColorBrush(Microsoft.UI.Colors.Black),
            HorizontalAlignment = alignment, VerticalAlignment = VerticalAlignment.Center,
            HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center,
            Content = new FontIcon { Glyph = glyph, FontSize = 12 }, Visibility = Visibility.Collapsed,
        };
        AutomationProperties.SetName(button, labelKey);
        AutomationProperties.SetAutomationId(button, automationId);
        ToolTipService.SetToolTip(button, labelKey);
        return button;
    }

    private void UpdateArrows()
    {
        var visibility = _pointerOverCard && Wallet.CardCount > 1 ? Visibility.Visible : Visibility.Collapsed;
        _previous.Visibility = ShowNeighbours && Wallet.CardCount > 1
            ? Wallet.SelectedIndex > 0 ? Visibility.Visible : Visibility.Collapsed : visibility;
        _next.Visibility = ShowNeighbours && Wallet.CardCount > 1
            ? Wallet.SelectedIndex < Wallet.CardCount - 1 ? Visibility.Visible : Visibility.Collapsed : visibility;
        _previous.IsEnabled = !Wallet.IsBusy && Wallet.SelectedIndex > 0;
        _next.IsEnabled = !Wallet.IsBusy && Wallet.SelectedIndex < Wallet.CardCount - 1;
    }

    private bool RouteVerticalWheel(PointerRoutedEventArgs e)
    {
        var pointer = e.GetCurrentPoint(this).Properties;
        if (pointer.IsHorizontalMouseWheel) return false;
        for (var ancestor = VisualTreeHelper.GetParent(this); ancestor is not null; ancestor = VisualTreeHelper.GetParent(ancestor))
        {
            if (ancestor is not ScrollViewer page || page.ScrollableHeight <= 0) continue;
            var offset = Math.Clamp(page.VerticalOffset - pointer.MouseWheelDelta * 0.5, 0, page.ScrollableHeight);
            page.ChangeView(null, offset, null, disableAnimation: true);
            return true;
        }
        return false;
    }

    private void Step(int delta)
    {
        var cards = Wallet.Items.Where(c => c.IsCard).ToList();
        if (cards.Count < 2 || Wallet.IsBusy) return;
        var current = Math.Clamp(Wallet.SelectedIndex, 0, cards.Count - 1);
        var target = Math.Clamp(current + delta, 0, cards.Count - 1);
        if (target != current) Select(cards[target]);
    }

    private void Select(IdentityCardContent item)
    {
        if (Wallet.IsBusy || item.IsSelected) return;
        if (PageSelected is not null)
        {
            for (var i = 0; i < Wallet.Items.Count; i++)
                if (ReferenceEquals(Wallet.Items[i], item)) { PageSelected.Invoke(this, i); return; }
        }
        else if (item.Reader is { } reader) CardSelected?.Invoke(this, reader);
    }

    protected override void OnKeyDown(KeyRoutedEventArgs e)
    {
        if (e.Key is VirtualKey.Left or VirtualKey.Right)
        {
            Step(e.Key == VirtualKey.Left ? -1 : 1);
            e.Handled = true;
            return;
        }
        base.OnKeyDown(e);
    }
}
