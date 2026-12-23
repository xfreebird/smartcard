using Microsoft.UI;
using Microsoft.UI.Windowing;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media.Imaging;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;
using Windows.Data.Pdf;
using Windows.Storage.Streams;

namespace MoldSign.App.Views;

/// <summary>
/// Native PDF preview. Placement is saved on the queued document, never on its source file. The pages that show the
/// stamp, the reason, the picture and the app's line are chosen here (spec/pdf/visible-signature.md, "Reason, pages,
/// picture"); the stamp on the page is the one the signing code draws (<see cref="PdfStampPlacement.Preview"/>).
/// </summary>
internal static class PdfStampEditor
{
    [DllImport("user32.dll")] private static extern nint GetAncestor(nint window, uint flags);
    [DllImport("user32.dll")] private static extern bool EnableWindow(nint window, bool enabled);
    [DllImport("user32.dll", EntryPoint="SetWindowLongPtrW")] private static extern nint SetOwner(nint window, int index, nint owner);

    internal static async Task<bool> ShowAsync(XamlRoot root, FileRow row, Action<PdfStampPlacement?>? onBatch = null, string? requester = null, CancellationToken cancellationToken = default, bool previewOnly = false)
    {
        var appLanguage = Microsoft.Windows.Globalization.ApplicationLanguages.PrimaryLanguageOverride;
        if (string.IsNullOrEmpty(appLanguage)) appLanguage = Microsoft.Windows.Globalization.ApplicationLanguages.Languages.FirstOrDefault() ?? "ro";
        var services = App.Current.Services;
        var stamps = services.Stamps;
        // A new stamp starts from the last choices; one that is edited keeps its own. A website's document is signed
        // with the standard reason unless the person names another here.
        var placement = (row.Stamp ?? stamps.NewStamp(website: requester is not null)) with { Language = PdfStampText.FromLocale(appLanguage) };
        var selection = StampPageSelection.From(placement);
        var pageCount = 0; var syncing = false; var closed = false;
        // The SVG file of this stamp, or the one chosen while the editor is open: offered again without the picker.
        var ownPicture = placement.Emblem is { Kind: PdfStampEmblemKind.Svg } own ? own.SvgData.ToArray() : null;
        var enabled = new ToggleSwitch { Header = Loc.Get("Stamp_Visible"), IsOn = !previewOnly, Visibility = previewOnly ? Visibility.Collapsed : Visibility.Visible,
            OnContent = Loc.Get("toggle_on"), OffContent = Loc.Get("toggle_off") };
        var queue = new CheckBox { Content = Loc.Get("Stamp_Queue") };
        var selected = new RadioButton { Content=Loc.Get("Stamp_SelectedPage"), GroupName="StampScope", IsChecked = selection.Scope == StampScope.SelectedPage };
        var all = new RadioButton { Content = Loc.Get("Stamp_AllPages"), GroupName="StampScope", IsChecked = selection.Scope == StampScope.AllPages };
        var chosen = new RadioButton { Content = Loc.Get("Stamp_ChosenPages"), GroupName="StampScope", IsChecked = selection.Scope == StampScope.ChosenPages };
        var pages = new TextBox { Header = Loc.Get("Stamp_PagesField"), PlaceholderText = Loc.Get("Stamp_PagesHint"), Text = selection.PagesText, HorizontalAlignment = HorizontalAlignment.Stretch };
        // Resolved in the editor's visual tree, as the groups below are.
        TextBlock Warning(string automationId) {
            var warning = (TextBlock)XamlReader.Load("""
                <TextBlock xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TextWrapping="Wrap"
                           Visibility="Collapsed" Foreground="{ThemeResource SystemFillColorCriticalBrush}" />
                """);
            AutomationProperties.SetAutomationId(warning, automationId);
            AutomationProperties.SetLiveSetting(warning, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
            return warning;
        }
        var pagesInvalid = Warning("StampPagesInvalid");
        var reason = new SignatureReasonPicker(placement.Reason, Loc.Get("Stamp_Reason"), "StampReason");
        var picture = new ComboBox { Header = Loc.Get("Stamp_Picture"), HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var key in (string[])["Stamp_PictureArms", "Stamp_PictureNone", "Stamp_PictureFile"]) picture.Items.Add(Loc.Get(key));
        var choose = new Button { Content = Loc.Get("Stamp_PictureChoose") };
        var pictureInvalid = Warning("StampPictureInvalid");
        pictureInvalid.Text = Loc.Get("Stamp_PictureInvalid");
        var appLine = new ToggleSwitch { Header = Loc.Get("Stamp_AppLine"), IsOn = placement.ShowsAppName, OnContent = Loc.Get("toggle_on"), OffContent = Loc.Get("toggle_off") };
        foreach (var (control, automationId) in new (FrameworkElement, string)[] { (enabled, "StampVisible"), (selected, "StampScopeSelected"), (all, "StampScopeAll"),
            (chosen, "StampScopeChosen"), (pages, "StampPages"), (picture, "StampPicture"), (choose, "StampPictureChoose"), (appLine, "StampAppLine"), (queue, "StampQueue") })
            AutomationProperties.SetAutomationId(control, automationId);
        var error = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var previewColumn = new StackPanel { Spacing=16, Padding=new Thickness(16) };
        var pageScroll = new ScrollViewer { Content=previewColumn, HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled };
        var options = new StackPanel { Spacing=16, Padding=new Thickness(20) };
        options.Children.Add(new TextBlock { Text=Loc.Get("Stamp_Title"), FontSize=20, FontWeight=Microsoft.UI.Text.FontWeights.SemiBold });
        Border Group(params UIElement[] children) {
            var stack=new StackPanel { Spacing=16, Padding=new Thickness(16) };
            foreach (var child in children) stack.Children.Add(child);
            // Resolve theme resources in the editor's visual tree, not the application's default theme.
            var border = (Border)XamlReader.Load("""
                <Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                        CornerRadius="8" Background="{ThemeResource LayerFillColorDefaultBrush}" />
                """);
            border.Child = stack;
            return border;
        }
        options.Children.Add(Group(enabled,new TextBlock { Text=Path.GetFileName(row.Path), TextWrapping=TextWrapping.Wrap, Opacity=.65 }));
        var scope=new StackPanel { Spacing=12 };
        scope.Children.Add(new TextBlock { Text=Loc.Get("Stamp_Scope") });
        scope.Children.Add(selected); scope.Children.Add(all); scope.Children.Add(chosen);
        scope.Children.Add(pages); scope.Children.Add(pagesInvalid);
        if (onBatch is not null) scope.Children.Add(queue);
        if (!previewOnly)
        {
            options.Children.Add(Group(scope));
            options.Children.Add(Group(reason.Kind, reason.OwnWords));
            options.Children.Add(Group(picture, choose, pictureInvalid, appLine));
            options.Children.Add(new TextBlock { Text=Loc.Get("Stamp_MoveHint"), TextWrapping=TextWrapping.Wrap, Opacity=.65 });
        }
        if (requester is not null) options.Children.Add(new TextBlock { Text=requester, TextWrapping=TextWrapping.Wrap });
        options.Children.Add(error);
        var editor = new Window { Title=Loc.Get("Stamp_Title") };
        var completion = new TaskCompletionSource<bool>();
        var apply = new Button { Content=Loc.Get(previewOnly ? "Action_Sign" : "Stamp_Save"), MinWidth=100, IsEnabled=false, Style=(Style)Application.Current.Resources["AccentButtonStyle"] };
        var cancel = new Button { Content=Loc.Get("Action_Cancel"), MinWidth=100 };
        AutomationProperties.SetAutomationId(cancel, "StampCancel");
        AutomationProperties.SetAutomationId(apply, "StampSave");
        var footer = new StackPanel { Orientation=Orientation.Horizontal, Spacing=12, HorizontalAlignment=HorizontalAlignment.Right, Margin=new Thickness(24,16,24,20) };
        footer.Children.Add(cancel); footer.Children.Add(apply);
        var chrome = (Grid)XamlReader.Load("""
            <Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                  Background="{ThemeResource ApplicationPageBackgroundThemeBrush}" />
            """);
        chrome.RequestedTheme = (root.Content as FrameworkElement)?.ActualTheme ?? ElementTheme.Default;
        chrome.ColumnDefinitions.Add(new ColumnDefinition { Width=new GridLength(1,GridUnitType.Star) });
        chrome.ColumnDefinitions.Add(new ColumnDefinition { Width=new GridLength(380) });
        chrome.Children.Add(pageScroll);
        var inspector=new Grid();
        inspector.RowDefinitions.Add(new RowDefinition { Height=new GridLength(1,GridUnitType.Star) });
        inspector.RowDefinitions.Add(new RowDefinition { Height=GridLength.Auto });
        inspector.Children.Add(new ScrollViewer { Content=options, HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled });
        Grid.SetRow(footer,1); inspector.Children.Add(footer);
        Grid.SetColumn(inspector,1); chrome.Children.Add(inspector);
        editor.Content=chrome;
        var scale=WindowHelpers.Scale(editor);
        var work=DisplayArea.GetFromWindowId(editor.AppWindow.Id,DisplayAreaFallback.Nearest).WorkArea;
        var windowWidth=Math.Min((int)(1100*scale),work.Width-40);
        var windowHeight=Math.Min((int)(850*scale),work.Height-40);
        editor.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(work.X+(work.Width-windowWidth)/2,work.Y+(work.Height-windowHeight)/2,windowWidth,windowHeight));
        // No WindowHelpers.ApplyCaptionTheme here: it colours the buttons for a title bar the app draws itself (the
        // main window). This window keeps the system's title bar, which follows the theme of Windows: with a dark
        // app on a light Windows the buttons came out white on a white bar.
        var owner=GetAncestor(Microsoft.UI.Win32Interop.GetWindowFromWindowId(root.ContentIslandEnvironment.AppWindowId),2);
        SetOwner(WindowHelpers.Handle(editor),-8,owner);
        var ownerWindow=AppWindow.GetFromWindowId(Microsoft.UI.Win32Interop.GetWindowIdFromWindow(owner));
        if (ownerWindow.Presenter is OverlappedPresenter ownerPresenter && editor.AppWindow.Presenter is OverlappedPresenter editorPresenter)
            editorPresenter.IsAlwaysOnTop=ownerPresenter.IsAlwaysOnTop;
        cancel.Click += (_,_) => editor.Close();
        apply.Click += (_,_) => { completion.TrySetResult(true); editor.Close(); };
        editor.Closed += (_,_) => { closed = true; completion.TrySetResult(false); };
        PdfDocument? document = null; InMemoryRandomAccessStream? source = null; var rendering = false; var resizing = false;
        static async Task<InMemoryRandomAccessStream> StreamOf(byte[] bytes) {
            var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream.GetOutputStreamAt(0))) { writer.WriteBytes(bytes); await writer.StoreAsync(); await writer.FlushAsync(); }
            stream.Seek(0);
            return stream;
        }
        // The stamp as it will be signed: the one-page PDF of the signing code, drawn over every page that shows it.
        var stampImages=new List<Image>(); BitmapImage? stampBitmap = null; var look = 0;
        async Task LookAsync() {
            var version = ++look; var drawn = placement; var holder = AppState.Current.Certificate?.CommonName ?? "";
            BitmapImage? bitmap = null;
            try {
                var pdf = await Task.Run(() => drawn.Preview(holder));
                using var data = await StreamOf(pdf);
                var stampDocument = await PdfDocument.LoadFromStreamAsync(data);
                using var stampPage = stampDocument.GetPage(0);
                using var rendered = new InMemoryRandomAccessStream();
                // Four pixels per point, transparent where the stamp is.
                await stampPage.RenderToStreamAsync(rendered, new PdfPageRenderOptions { DestinationWidth=960, DestinationHeight=384, BackgroundColor=Colors.Transparent });
                bitmap = new BitmapImage(); await bitmap.SetSourceAsync(rendered);
            }
            // A picture or a name the stamp cannot draw: signing says so; the box stays to show the position.
            catch (CardException) { bitmap = null; }
            catch (Exception e) { AppLog.Error(e); bitmap = null; }
            if (version != look || closed) return;
            stampBitmap = bitmap;
            foreach (var image in stampImages) image.Source = stampBitmap;
        }
        void Look() => _ = LookAsync();
        var overlays=new List<Action>();
        var pageLayouts=new List<Action>();
        void LayoutPages() {
            foreach (var layout in pageLayouts) layout();
            Overlay();
        }
        pageScroll.SizeChanged += (_,_) => LayoutPages();
        void Overlay() {
            foreach (var refresh in overlays) refresh();
            var listed = selection.Scope == StampScope.ChosenPages;
            var valid = selection.IsValid(pageCount);
            apply.IsEnabled = !enabled.IsOn || document is not null && !rendering && string.IsNullOrEmpty(error.Text) && valid;
            // The options describe a stamp of this document: they wait for its pages.
            var editable = enabled.IsOn && document is not null;
            all.IsEnabled=selected.IsEnabled=chosen.IsEnabled=pages.IsEnabled=picture.IsEnabled=choose.IsEnabled=appLine.IsEnabled=editable;
            reason.IsEnabled=editable;
            pages.Visibility = listed ? Visibility.Visible : Visibility.Collapsed;
            pagesInvalid.Visibility = listed && document is not null && !valid ? Visibility.Visible : Visibility.Collapsed;
            choose.Visibility = placement.Emblem?.Kind == PdfStampEmblemKind.Svg ? Visibility.Visible : Visibility.Collapsed;
        }
        // The controls follow the selection; their own events are ignored meanwhile.
        void ShowScope() {
            syncing = true;
            selected.IsChecked = selection.Scope == StampScope.SelectedPage; all.IsChecked = selection.Scope == StampScope.AllPages;
            chosen.IsChecked = selection.Scope == StampScope.ChosenPages;
            if (pages.Text != selection.PagesText) pages.Text = selection.PagesText;
            syncing = false;
        }
        void Choose(StampScope scope) {
            if (syncing) return;
            selection = selection.Choosing(scope, placement.Page, pageCount); ShowScope(); Overlay();
        }
        // Working on a page that a list does not name adds it to the list.
        void Focus(int page) {
            var focused = selection.Focusing(page, pageCount);
            if (focused == selection) return;
            selection = focused; ShowScope();
        }
        void ShowPicture() {
            syncing = true;
            picture.SelectedIndex = (placement.Emblem ?? PdfStampEmblem.CoatOfArms).Kind switch { PdfStampEmblemKind.None => 1, PdfStampEmblemKind.Svg => 2, _ => 0 };
            syncing = false;
        }
        async Task ChoosePictureAsync() {
            string? file = null;
            try { file = await WindowHelpers.PickFileAsync(editor.AppWindow.Id, ".svg"); }
            catch (Exception e) when (e is COMException or InvalidOperationException) { AppLog.Error(e); }
            if (closed) return;
            if (file is not null) {
                // Measured before it is read; a drawing the stamp cannot show is refused here, not at signing.
                var svg = await Task.Run(() => StampPreferences.ReadPicture(file));
                if (closed) return;
                pictureInvalid.Visibility = svg is null ? Visibility.Visible : Visibility.Collapsed;
                if (svg is not null) { ownPicture = svg; placement = placement with { Emblem = PdfStampEmblem.Svg(svg) }; Look(); }
            }
            // Cancelled or refused: the picture stays the one it was.
            ShowPicture(); Overlay();
        }
        async Task RenderAsync() {
            if (document is null) return;
            rendering=true;
            for (var pageIndex=0;pageIndex<document.PageCount;pageIndex++) {
                var index=pageIndex;
                using var page=document.GetPage((uint)index);
        var preview = new Canvas { Width = 500, Height = 480, Background = new SolidColorBrush(Colors.White) };
        var image = new Image(); preview.Children.Add(image);
        var artwork = new Image { Stretch = Stretch.Fill, Source = stampBitmap };
        stampImages.Add(artwork);
        var stamp = new Border { BorderBrush = (Brush)Application.Current.Resources["AccentFillColorDefaultBrush"], BorderThickness = new Thickness(1),
            Child = artwork };
        preview.Children.Add(stamp);
        var handles = new List<Thumb>();
                var pageRatio=page.Size.Width/page.Size.Height;
                void LayoutPage() {
                    // Show approximately 90% of a portrait page vertically, without horizontal clipping.
                    var width=Math.Max(1,pageScroll.ActualWidth-40);
                    var height=Math.Max(1,pageScroll.ActualHeight-32)/.9;
                    preview.Width=Math.Min(width,height*pageRatio);
                    preview.Height=preview.Width/pageRatio;
                    image.Width=preview.Width; image.Height=preview.Height;
                }
                pageLayouts.Add(LayoutPage); LayoutPage();
                using var stream=new InMemoryRandomAccessStream();
                await page.RenderToStreamAsync(stream,new PdfPageRenderOptions { DestinationWidth=1600 });
                var bitmap=new BitmapImage(); await bitmap.SetSourceAsync(stream); image.Source=bitmap;
                var badge=new TextBlock { HorizontalAlignment=HorizontalAlignment.Center, Margin=new Thickness(0,8,0,0) };
                var card=new StackPanel { HorizontalAlignment=HorizontalAlignment.Center }; card.Children.Add(preview); card.Children.Add(badge); previewColumn.Children.Add(card);
                overlays.Add(() => {
                    var visible=enabled.IsOn && selection.Shows(index, placement.Page, pageCount);
                    stamp.Visibility=visible ? Visibility.Visible : Visibility.Collapsed;
                    stamp.Width=preview.Width*placement.Width; stamp.Height=preview.Height*placement.Height;
                    Canvas.SetLeft(stamp,preview.Width*placement.X); Canvas.SetTop(stamp,preview.Height*placement.Y);
                    for (var corner=0;corner<handles.Count;corner++) {
                        handles[corner].Visibility=stamp.Visibility;
                        Canvas.SetLeft(handles[corner],preview.Width*(placement.X+(corner%2==1 ? placement.Width : 0))-8);
                        Canvas.SetTop(handles[corner],preview.Height*(placement.Y+(corner>=2 ? placement.Height : 0))-8);
                    }
                    badge.Text=$"{(visible ? "✓  " : "")}{index+1} / {document.PageCount}";
                });
        void Move(Windows.Foundation.Point point)
        {
            if (!enabled.IsOn || rendering || resizing || preview.Width <= 0) return;
            placement = placement with { Page=index, X = Math.Clamp(point.X / preview.Width - placement.Width / 2, 0, 1 - placement.Width),
                Y = Math.Clamp(point.Y / preview.Height - placement.Height / 2, 0, 1 - placement.Height) }; Focus(index); Overlay();
        }
        preview.PointerPressed += (_, e) => { if (e.OriginalSource is Thumb) return; preview.CapturePointer(e.Pointer); Move(e.GetCurrentPoint(preview).Position); };
        preview.PointerMoved += (_, e) => { if (e.GetCurrentPoint(preview).Properties.IsLeftButtonPressed) Move(e.GetCurrentPoint(preview).Position); };
        preview.PointerReleased += (_, e) => preview.ReleasePointerCapture(e.Pointer);

        for (var corner = 0; corner < 4; corner++) {
            var cornerIndex = corner; var start = placement; double dx=0,dy=0;
            var handle = new Thumb { Width=16, Height=16, Background=(Brush)Application.Current.Resources["AccentFillColorDefaultBrush"], BorderBrush=new SolidColorBrush(Colors.White), BorderThickness=new Thickness(2) };
            AutomationProperties.SetName(handle, Loc.Get("Stamp_Size"));
            handle.DragStarted += (_, _) => { resizing=true; placement=placement with { Page=index }; Focus(index); start=placement; dx=0; dy=0; };
            handle.DragCompleted += (_, _) => resizing=false;
            handle.DragDelta += (_, e) => { dx+=e.HorizontalChange/preview.Width; dy+=e.VerticalChange/preview.Height; placement=start.Resized(cornerIndex,dx,dy); Overlay(); };
            handle.KeyDown += (_, e) => {
                if (e.Key is Windows.System.VirtualKey.Left or Windows.System.VirtualKey.Right) {
                    placement=placement.Resized(cornerIndex,(e.Key==Windows.System.VirtualKey.Right ? .02 : -.02)*(cornerIndex%2==1 ? 1 : -1),0); Overlay(); e.Handled=true;
                }
            };
            handles.Add(handle); preview.Children.Add(handle);
        }
            }
            rendering=false; Overlay();
        }
        enabled.Toggled += (_,_) => Overlay();
        selected.Checked += (_,_) => Choose(StampScope.SelectedPage);
        all.Checked += (_,_) => Choose(StampScope.AllPages);
        chosen.Checked += (_,_) => Choose(StampScope.ChosenPages);
        pages.TextChanged += (_,_) => { if (syncing || pages.Text == selection.PagesText) return; selection = selection with { PagesText = pages.Text }; Overlay(); };
        reason.Changed += value => { placement = placement with { Reason = value }; Look(); };
        picture.SelectionChanged += async (_,_) => {
            if (syncing) return;
            pictureInvalid.Visibility = Visibility.Collapsed;
            switch (picture.SelectedIndex) {
                case 1: placement = placement with { Emblem = PdfStampEmblem.None }; break;
                case 2:
                    // The file chosen last is offered again; without one the person chooses now.
                    var saved = ownPicture ?? await Task.Run(() => stamps.PictureFile);
                    if (closed) return;
                    if (saved is null) { await ChoosePictureAsync(); return; }
                    placement = placement with { Emblem = PdfStampEmblem.Svg(saved) };
                    break;
                default: placement = placement with { Emblem = PdfStampEmblem.CoatOfArms }; break;
            }
            Look(); Overlay();
        };
        choose.Click += async (_,_) => { pictureInvalid.Visibility = Visibility.Collapsed; await ChoosePictureAsync(); };
        appLine.Toggled += (_,_) => { if (placement.ShowsAppName == appLine.IsOn) return; placement = placement with { ShowsAppName = appLine.IsOn }; Look(); };
        ShowPicture(); Overlay();
        if (!previewOnly) Look();
        try {
                var bytes = await File.ReadAllBytesAsync(row.Path, cancellationToken);
                placement = placement with { DocumentSHA256 = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes)) };
                // Preview the same private bytes bound to the placement, including provider-backed files.
                source = await StreamOf(bytes);
                document = await PdfDocument.LoadFromStreamAsync(source); pageCount = (int)document.PageCount;
                pagesInvalid.Text = Loc.Format("Stamp_PagesInvalid", pageCount);
                await RenderAsync();
            }
        catch (Exception e) { rendering=false; error.Text = e.Message; services.Diagnostics.ShownError(e); Overlay(); }
        try
        {
            cancellationToken.ThrowIfCancellationRequested();
            using var registration = cancellationToken.Register(() => editor.DispatcherQueue.TryEnqueue(() => editor.Close()));
            EnableWindow(owner,false);
            editor.Activate();
            var applied = await completion.Task;
            cancellationToken.ThrowIfCancellationRequested();
            if (applied)
            {
                // Apply waits for a list that can be used, so a stamp that is on always has its pages.
                var stamp = enabled.IsOn ? selection.Apply(placement, pageCount) : null;
                if (enabled.IsOn && stamp is null) return false;
                row.Stamp = stamp;
                if (stamp is not null)
                {
                    // The reason, the picture and the app's line are offered next time.
                    stamps.Remember(stamp);
                    services.Settings.Save();
                }
                if (queue.IsChecked == true) onBatch?.Invoke(row.Stamp);
            }
            return applied;
        }
        finally { EnableWindow(owner,true); source?.Dispose(); }
    }
}
