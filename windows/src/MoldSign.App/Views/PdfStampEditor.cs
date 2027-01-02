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
/// A signing request of a local MCP client, shown for one decision: the exact bytes that would be signed, never a
/// path. <see cref="Stamp"/> is null when the client asked for none; the picture and the app's line come from this
/// computer's own choices, never from the client.
/// </summary>
/// <param name="Romanian">The card that would sign is a Romanian identity card: the stamp is shown as that card draws it.</param>
internal sealed record McpReviewRequest(byte[] Pdf, string FileName, string Client, string Holder, string DocumentHash,
    string CertificateHash, string? Phone, PdfStampPlacement? Stamp, bool Romanian = false);

/// <summary>
/// Native PDF preview. Placement is saved on the queued document, never on its source file. The pages that show the
/// stamp, the reason, the picture and the app's line are chosen here (spec/pdf/visible-signature.md, "Reason, pages,
/// picture"); the stamp on the page is the one the signing code draws (<see cref="PdfStampPlacement.Preview"/>).
/// Where the stamp stands on each page, and what a click, a drag or a key does to it, is decided by
/// <see cref="StampEditorModel"/> ("A place of its own on each page"): this window draws and reports.
/// The card that would sign adjusts the same editor (spec/country-profiles.md): for a Romanian identity card the
/// stamp is drawn as that card's, the Moldovan coat of arms is not among the pictures, and the handwritten
/// signature read from the card is one more picture while it is open.
/// </summary>
internal static class PdfStampEditor
{
    [DllImport("user32.dll")] private static extern nint GetAncestor(nint window, uint flags);
    [DllImport("user32.dll")] private static extern bool EnableWindow(nint window, bool enabled);
    [DllImport("user32.dll", EntryPoint="SetWindowLongPtrW")] private static extern nint SetOwner(nint window, int index, nint owner);

    /// <param name="handwriting">A placement that carries the open handwritten signature of the card that signs; null: not offered.</param>
    internal static Task<bool> ShowAsync(XamlRoot root, FileRow row, Action<PdfStampPlacement?>? onBatch = null, string? requester = null, CancellationToken cancellationToken = default, McpReviewRequest? review = null,
        PdfStampPlacement? handwriting = null)
    {
        if (review is not null) row.Stamp = review.Stamp;
        return ShowWindowAsync(root, [row], review is null ? null : [review], onBatch, requester, cancellationToken, handwriting);
    }

    internal static async Task<PdfStampPlacement?[]?> ReviewAsync(XamlRoot root, McpReviewRequest[] requests, CancellationToken token)
    {
        var rows = requests.Select(request => new FileRow(request.FileName) { Stamp = request.Stamp }).ToArray();
        if (!await ShowWindowAsync(root, rows, requests, null, null, token, null)) return null;
        return rows.Select(row => row.Stamp).ToArray();
    }

    // The owner stays modal throughout the review. A change of PDF replaces the preview in this window,
    // preserving the edits in its row and releasing the previous PDF's rendered pages.
    private static async Task<bool> ShowWindowAsync(XamlRoot root, FileRow[] rows, McpReviewRequest[]? requests,
        Action<PdfStampPlacement?>? onBatch, string? requester, CancellationToken cancellationToken, PdfStampPlacement? handwriting)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var title = rows.Length > 1 ? Loc.Format("automation_mcp_batch_title", rows.Length)
            : Loc.Get(requests is null ? "Stamp_Title" : "automation_mcp_review_title");
        var editor = new Window { Title = title };
        editor.AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico"));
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
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        var dismissed = false;
        void Closed(object sender, WindowEventArgs args) { dismissed = true; lifetime.Cancel(); }
        editor.Closed += Closed;
        var visited = new bool[rows.Length];
        var current = 0;
        EnableWindow(owner, false);
        try
        {
            while (!lifetime.IsCancellationRequested)
            {
                var target = await ShowDocumentAsync(root, editor, rows, current, visited, requests?[current], onBatch, requester, lifetime.Token, handwriting);
                if (target is null || lifetime.IsCancellationRequested) return false;
                visited[current] = true;
                if (target == current) return visited.All(value => value);
                current = target.Value;
            }
            return false;
        }
        finally
        {
            editor.Closed -= Closed;
            EnableWindow(owner, true);
            if (!dismissed) editor.Close();
        }
    }

    // Null means reject, another index navigates, and only the explicit approval button returns this index.
    private static async Task<int?> ShowDocumentAsync(XamlRoot root, Window editor, FileRow[] rows, int current,
        bool[] visited, McpReviewRequest? review, Action<PdfStampPlacement?>? onBatch, string? requester, CancellationToken cancellationToken,
        PdfStampPlacement? handwriting)
    {
        var row = rows[current];
        var batch = rows.Length > 1;
        // The card that would sign: a client's request names it, a queued document knows its signer.
        var romanian = review?.Romanian ?? (row.Signer is { } signer && RomanianCEIProfile.Issued(signer));
        var finalReview = visited.Where((_, index) => index != current).All(value => value);
        // A single PDF with no suggested stamp keeps the original preview-only experience.
        var previewOnly = !batch && review is { Stamp: null };
        var appLanguage = Microsoft.Windows.Globalization.ApplicationLanguages.PrimaryLanguageOverride;
        if (string.IsNullOrEmpty(appLanguage)) appLanguage = Microsoft.Windows.Globalization.ApplicationLanguages.Languages.FirstOrDefault() ?? "ro";
        var services = App.Current.Services;
        var stamps = services.Stamps;
        // A new stamp starts from the last choices; one that is edited keeps its own. A website's document is signed
        // with the standard reason unless the person names another here.
        var model = new StampEditorModel((row.Stamp ?? stamps.NewStamp(website: requester is not null || review is not null)) with { Language = PdfStampText.FromLocale(appLanguage), IsRomanian = romanian });
        // The handwritten signature this editor can show: the one handed in, or the one the stamp already carries.
        var ink = romanian ? handwriting ?? (model.Placement.IsHandwritten ? model.Placement : null) : null;
        var syncing = false; var closed = false;
        // The picture of this stamp, or the one chosen while the editor is open: offered again without the picker.
        static bool IsOwn(PdfStampEmblem? emblem) => emblem?.Kind is PdfStampEmblemKind.Svg or PdfStampEmblemKind.Raster;
        var ownPicture = IsOwn(model.Placement.Emblem) ? model.Placement.Emblem : null;
        var enabled = new ToggleSwitch { Header = Loc.Get("Stamp_Visible"), IsOn = review is null || row.Stamp is not null, Visibility = previewOnly ? Visibility.Collapsed : Visibility.Visible,
            OnContent = Loc.Get("toggle_on"), OffContent = Loc.Get("toggle_off") };
        var queue = new CheckBox { Content = Loc.Get("Stamp_Queue") };
        var selected = new RadioButton { Content=Loc.Get("Stamp_SelectedPage"), GroupName="StampScope", IsChecked = model.Selection.Scope == StampScope.SelectedPage };
        var all = new RadioButton { Content = Loc.Get("Stamp_AllPages"), GroupName="StampScope", IsChecked = model.Selection.Scope == StampScope.AllPages };
        var chosen = new RadioButton { Content = Loc.Get("Stamp_ChosenPages"), GroupName="StampScope", IsChecked = model.Selection.Scope == StampScope.ChosenPages };
        var pages = new TextBox { Header = Loc.Get("Stamp_PagesField"), PlaceholderText = Loc.Get("Stamp_PagesHint"), Text = model.Selection.PagesText, HorizontalAlignment = HorizontalAlignment.Stretch };
        // Shown while the stamp is on more than one page. Off: each page keeps a place of its own, and the hint says so.
        var samePlace = new ToggleSwitch { Header = Loc.Get("Stamp_SamePlace"), IsOn = model.SamePlace, Visibility = Visibility.Collapsed,
            OnContent = Loc.Get("toggle_on"), OffContent = Loc.Get("toggle_off") };
        var ownPlaceHint = new TextBlock { Text = Loc.Get("Stamp_OwnPlaceHint"), TextWrapping = TextWrapping.Wrap, Opacity = .65, Visibility = Visibility.Collapsed };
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
        var reason = new SignatureReasonPicker(model.Placement.Reason, Loc.Get("Stamp_Reason"), "StampReason");
        var picture = new ComboBox { Header = Loc.Get("Stamp_Picture"), HorizontalAlignment = HorizontalAlignment.Stretch };
        // No Moldovan coat of arms for a Romanian card; its handwritten signature is one more picture.
        const string Arms = "Stamp_PictureArms", NoPicture = "Stamp_PictureNone", OwnFile = "Stamp_PictureFile", Ink = "ro_handwriting";
        var pictures = new List<string>();
        if (!romanian) pictures.Add(Arms);
        pictures.Add(NoPicture); pictures.Add(OwnFile);
        if (ink is not null) pictures.Add(Ink);
        foreach (var key in pictures)
            picture.Items.Add(key == Ink ? Loc.Get("ro_use_handwriting") : Loc.Get(key));
        var choose = new Button { Content = Loc.Get("Stamp_PictureChoose") };
        var pictureInvalid = Warning("StampPictureInvalid");
        pictureInvalid.Text = Loc.Get("Stamp_PictureInvalid");
        // A handwritten signature is drawn alone: the switch keeps the last choice for the other pictures.
        var appLine = new ToggleSwitch { Header = Loc.Get("Stamp_AppLine"), IsOn = model.Placement.IsHandwritten ? stamps.ShowsAppName : model.Placement.ShowsAppName, OnContent = Loc.Get("toggle_on"), OffContent = Loc.Get("toggle_off") };
        foreach (var (control, automationId) in new (FrameworkElement, string)[] { (enabled, "StampVisible"), (selected, "StampScopeSelected"), (all, "StampScopeAll"),
            (chosen, "StampScopeChosen"), (pages, "StampPages"), (samePlace, "StampSamePlace"), (ownPlaceHint, "StampOwnPlaceHint"),
            (picture, "StampPicture"), (choose, "StampPictureChoose"), (appLine, "StampAppLine"), (queue, "StampQueue") })
            AutomationProperties.SetAutomationId(control, automationId);
        var error = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var previewColumn = new StackPanel { Spacing=16, Padding=new Thickness(16) };
        var pageScroll = new ScrollViewer { Content=previewColumn, HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled };
        var options = new StackPanel { Spacing=16, Padding=new Thickness(20) };
        if (review is not null) options.Children.Add(McpReviewHeader.Create(review, batch));
        if (!previewOnly) options.Children.Add(new TextBlock { Text=Loc.Get("Stamp_Title"), FontSize=20, FontWeight=Microsoft.UI.Text.FontWeights.SemiBold });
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
        if (batch) options.Children.Add(Group(enabled));
        else if (!previewOnly) options.Children.Add(Group(enabled,new TextBlock { Text=review?.FileName ?? Path.GetFileName(row.Path), TextWrapping=TextWrapping.Wrap, Opacity=.65 }));
        var scope=new StackPanel { Spacing=12 };
        scope.Children.Add(new TextBlock { Text=Loc.Get("Stamp_Scope") });
        scope.Children.Add(selected); scope.Children.Add(all); scope.Children.Add(chosen);
        scope.Children.Add(pages); scope.Children.Add(pagesInvalid);
        scope.Children.Add(samePlace); scope.Children.Add(ownPlaceHint);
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
        var completion = new TaskCompletionSource<int?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var approve = batch ? Loc.Format("automation_mcp_batch_approve", rows.Length) : Loc.Get(review is null ? "Stamp_Save" : "automation_approve");
        var apply = new Button { Content=approve, MinWidth=100, IsEnabled=false, Style=(Style)Application.Current.Resources["AccentButtonStyle"] };
        var cancel = new Button { Content=Loc.Get(review is null ? "Action_Cancel" : "automation_reject"), MinWidth=100 };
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
        // The pages, and under them the page shown, the way to the next one and the zoom.
        var pageCards=new List<FrameworkElement>(); var pageImages=new List<Image>(); var zoom=1.0; var shownPage=0;
        Button Tool(string key,string glyph,string automationId) {
            var button=new Button { Content=new FontIcon { Glyph=glyph, FontSize=14 }, Style=(Style)Application.Current.Resources["SubtleButtonStyle"] };
            AutomationProperties.SetName(button,Loc.Get(key)); ToolTipService.SetToolTip(button,Loc.Get(key));
            AutomationProperties.SetAutomationId(button,automationId);
            return button;
        }
        var previousPage=Tool("stamp_previous_page","\uE70E","StampPreviousPage"); var nextPage=Tool("stamp_next_page","\uE70D","StampNextPage");
        var zoomOut=Tool("automation_mcp_zoom_out","\uE71F","StampZoomOut"); var zoomIn=Tool("automation_mcp_zoom_in","\uE8A3","StampZoomIn");
        var fit=Tool("automation_mcp_fit","\uE9A6","StampFit");
        var pageLabel=new TextBlock { VerticalAlignment=VerticalAlignment.Center, Margin=new Thickness(8,0,8,0) };
        AutomationProperties.SetAutomationId(pageLabel,"StampPageNumber");
        var tools=new StackPanel { Orientation=Orientation.Horizontal, HorizontalAlignment=HorizontalAlignment.Center, Spacing=4, Margin=new Thickness(0,6,0,6) };
        foreach (var tool in (UIElement[])[previousPage,pageLabel,nextPage,zoomOut,zoomIn,fit]) tools.Children.Add(tool);
        var viewer=new Grid();
        viewer.RowDefinitions.Add(new RowDefinition { Height=new GridLength(1,GridUnitType.Star) });
        viewer.RowDefinitions.Add(new RowDefinition { Height=GridLength.Auto });
        viewer.Children.Add(pageScroll); Grid.SetRow(tools,1); viewer.Children.Add(tools);
        chrome.Children.Add(viewer);
        double TopOf(FrameworkElement card) => card.TransformToVisual(previewColumn).TransformPoint(default).Y;
        void ShowPage() {
            // The page that holds the middle of the view.
            var middle=pageScroll.VerticalOffset+pageScroll.ViewportHeight/2; var page=0;
            for (var index=0;index<pageCards.Count;index++) if (TopOf(pageCards[index])<=middle) page=index;
            shownPage=page;
            tools.Visibility=pageCards.Count==0 ? Visibility.Collapsed : Visibility.Visible;
            pageLabel.Text=Loc.Format("automation_mcp_pages",page+1,pageCards.Count);
            previousPage.IsEnabled=page>0; nextPage.IsEnabled=page<pageCards.Count-1;
            zoomOut.IsEnabled=zoom>.5; zoomIn.IsEnabled=zoom<4;
        }
        void GoTo(int page) {
            if (page<0||page>=pageCards.Count) return;
            pageScroll.ChangeView(null,TopOf(pageCards[page])+previewColumn.Padding.Top-8,null);
        }
        pageScroll.ViewChanged += (_,_) => ShowPage();
        previousPage.Click += (_,_) => GoTo(shownPage-1); nextPage.Click += (_,_) => GoTo(shownPage+1);
        var inspector=new Grid();
        inspector.RowDefinitions.Add(new RowDefinition { Height=GridLength.Auto });
        inspector.RowDefinitions.Add(new RowDefinition { Height=new GridLength(1,GridUnitType.Star) });
        inspector.RowDefinitions.Add(new RowDefinition { Height=GridLength.Auto });
        Action<bool>? enableNavigation = null;
        if (batch)
        {
            // Keep navigation visible when the inspector scrolls. Switching documents saves the current draft.
            var navigation = new Grid { Margin = new Thickness(20, 16, 20, 0), ColumnSpacing = 8 };
            navigation.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            navigation.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            navigation.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var previous = Tool("automation_mcp_batch_previous", "\uE76B", "McpPreviousDocument");
            var next = Tool("automation_mcp_batch_next", "\uE76C", "McpNextDocument");
            previous.VerticalAlignment = next.VerticalAlignment = VerticalAlignment.Bottom;
            previous.Click += (_, _) => completion.TrySetResult(current - 1);
            next.Click += (_, _) => completion.TrySetResult(current + 1);
            var files = new ComboBox
            {
                Header = Loc.Format("automation_mcp_batch_document", current + 1, rows.Length),
                HorizontalAlignment = HorizontalAlignment.Stretch,
            };
            AutomationProperties.SetAutomationId(files, "McpDocumentSelector");
            for (var i = 0; i < rows.Length; i++) files.Items.Add($"{(visited[i] ? "✓  " : "")}{i + 1}. {rows[i].Name}");
            files.SelectedIndex = current;
            enableNavigation = ready =>
            {
                previous.IsEnabled = ready && current > 0;
                next.IsEnabled = ready && current + 1 < rows.Length;
                files.IsEnabled = ready;
            };
            files.SelectionChanged += (_, _) =>
            {
                if (files.SelectedIndex >= 0 && files.SelectedIndex != current) completion.TrySetResult(files.SelectedIndex);
            };
            navigation.Children.Add(previous);
            Grid.SetColumn(files, 1); navigation.Children.Add(files);
            Grid.SetColumn(next, 2); navigation.Children.Add(next);
            inspector.Children.Add(navigation);
        }
        var scroller = new ScrollViewer { Content=options, HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled };
        Grid.SetRow(scroller, 1); inspector.Children.Add(scroller);
        Grid.SetRow(footer,2); inspector.Children.Add(footer);
        Grid.SetColumn(inspector,1); chrome.Children.Add(inspector);
        editor.Content=chrome;
        cancel.Click += (_,_) => completion.TrySetResult(null);
        apply.Click += (_,_) => { if (apply.IsEnabled) completion.TrySetResult(current); };
        // A client's request is approved by that one button only: Return and Escape are ways out, except where Return
        // ends the typing in a text field.
        if (review is not null) chrome.PreviewKeyDown += (_,e) => {
            if (e.Key is not (Windows.System.VirtualKey.Enter or Windows.System.VirtualKey.Escape)) return;
            var editing = e.OriginalSource is TextBox || batch && e.OriginalSource is ComboBox or ComboBoxItem;
            if (e.Key == Windows.System.VirtualKey.Enter && editing) return;
            e.Handled=true; completion.TrySetResult(null);
        };

        PdfDocument? document = null; InMemoryRandomAccessStream? source = null; var rendering = true; var resizing = false;
        static async Task<InMemoryRandomAccessStream> StreamOf(byte[] bytes) {
            var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream.GetOutputStreamAt(0))) { writer.WriteBytes(bytes); await writer.StoreAsync(); await writer.FlushAsync(); }
            stream.Seek(0);
            return stream;
        }
        // The stamp as it will be signed: the one-page PDF of the signing code, drawn over every page that shows it.
        var stampImages=new List<Image>(); BitmapImage? stampBitmap = null; var look = 0; var drawnLook = -1;
        async Task LookAsync() {
            var version = ++look; var drawn = model.Placement; var holder = review?.Holder ?? AppState.Current.Certificate?.CommonName ?? "";
            BitmapImage? bitmap = null;
            try {
                bitmap = await StampPreview.RenderAsync(drawn, holder);
            }
            // A picture or a name the stamp cannot draw: signing says so; the box stays to show the position.
            catch (CardException) { bitmap = null; }
            catch (Exception e) { AppLog.Error(e); bitmap = null; }
            if (version != look || closed) return;
            stampBitmap = bitmap;
            foreach (var image in stampImages) image.Source = stampBitmap;
            if (bitmap is not null) drawnLook = version;
            Overlay();
        }
        // What is drawn now is not yet what the choices say: a client's request waits for it.
        void Look() { _ = LookAsync(); Overlay(); }
        var overlays=new List<Action>();
        var pageLayouts=new List<Action>();
        void LayoutPages() {
            foreach (var layout in pageLayouts) layout();
            Overlay();
        }
        pageScroll.SizeChanged += (_,_) => { LayoutPages(); ShowPage(); };
        void Zoom(double value) {
            var page=shownPage;
            zoom=Math.Clamp(value,.5,4);
            pageScroll.HorizontalScrollBarVisibility=zoom>1 ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled;
            LayoutPages(); previewColumn.UpdateLayout(); GoTo(page); ShowPage();
        }
        zoomOut.Click += (_,_) => Zoom(zoom/1.25); zoomIn.Click += (_,_) => Zoom(zoom*1.25); fit.Click += (_,_) => Zoom(1);
        void Overlay() {
            foreach (var refresh in overlays) refresh();
            var listed = model.Selection.Scope == StampScope.ChosenPages;
            var valid = model.IsValid;
            var readable = document is not null && !rendering && string.IsNullOrEmpty(error.Text);
            // A client's document is approved once it was shown, and its stamp once it is drawn as it will be signed.
            var ready = review is null ? !enabled.IsOn || readable && valid
                : readable && (previewOnly || !enabled.IsOn || valid && drawnLook == look);
            // A handwritten signature is saved only once it is drawn as it will be signed.
            var handwritten = model.Placement.IsHandwritten;
            if (handwritten && enabled.IsOn) ready &= drawnLook == look;
            enableNavigation?.Invoke(ready);
            apply.IsEnabled = ready && finalReview;
            // The options describe a stamp of this document: they wait for its pages.
            var editable = enabled.IsOn && document is not null;
            all.IsEnabled=selected.IsEnabled=chosen.IsEnabled=pages.IsEnabled=samePlace.IsEnabled=picture.IsEnabled=choose.IsEnabled=editable;
            // The handwritten signature is drawn alone, and belongs to one card: no line of the app, no other document.
            appLine.IsEnabled=editable && !handwritten;
            queue.IsEnabled=!handwritten;
            if (handwritten) queue.IsChecked=false;
            reason.IsEnabled=editable;
            pages.Visibility = listed ? Visibility.Visible : Visibility.Collapsed;
            pagesInvalid.Visibility = listed && document is not null && !valid ? Visibility.Visible : Visibility.Collapsed;
            // The switch has something to decide only while the stamp is on more than one page. It follows the model,
            // which turns it on by itself when the stamp is put on one page.
            if (samePlace.IsOn != model.SamePlace) samePlace.IsOn = model.SamePlace;
            // Under the switch: each page is moved alone, and the page whose place every page takes when it is turned on.
            if (model.ShowsOwnPlaceHint) ownPlaceHint.Text = Loc.Get("Stamp_OwnPlaceHint") + " " + Loc.Format("Stamp_SamePlaceSource", model.SharedPlaceSource + 1);
            samePlace.Visibility = enabled.IsOn && model.OffersSamePlace ? Visibility.Visible : Visibility.Collapsed;
            ownPlaceHint.Visibility = enabled.IsOn && model.ShowsOwnPlaceHint ? Visibility.Visible : Visibility.Collapsed;
            choose.Visibility = !handwritten && IsOwn(model.Placement.Emblem) ? Visibility.Visible : Visibility.Collapsed;
        }
        // The controls follow the selection; their own events are ignored meanwhile.
        void ShowScope() {
            syncing = true;
            selected.IsChecked = model.Selection.Scope == StampScope.SelectedPage; all.IsChecked = model.Selection.Scope == StampScope.AllPages;
            chosen.IsChecked = model.Selection.Scope == StampScope.ChosenPages;
            if (pages.Text != model.Selection.PagesText) pages.Text = model.Selection.PagesText;
            syncing = false;
        }
        void Choose(StampScope scope) {
            if (syncing) return;
            model.Choose(scope); ShowScope(); Overlay();
        }
        // After the model worked on a page: a list that gained the page shows it, and every page is drawn where its stamp stands now.
        void Edited() { ShowScope(); Overlay(); }
        void ShowPicture() {
            syncing = true;
            // A Romanian card's stamp without a picture of its own has none, whatever was chosen for other cards.
            var shown = model.Placement.IsHandwritten ? Ink : (model.Placement.Emblem ?? PdfStampEmblem.CoatOfArms).Kind switch
                { PdfStampEmblemKind.None => NoPicture, PdfStampEmblemKind.Svg or PdfStampEmblemKind.Raster => OwnFile, _ => romanian ? NoPicture : Arms };
            picture.SelectedIndex = pictures.IndexOf(shown);
            syncing = false;
        }
        async Task ChoosePictureAsync() {
            string? file = null;
            try { file = await WindowHelpers.PickFileAsync(editor.AppWindow.Id, StampPictureImport.Extensions); }
            catch (Exception e) when (e is COMException or InvalidOperationException) { AppLog.Error(e); }
            if (closed) return;
            if (file is not null) {
                // Measured before it is read; a picture the stamp cannot show is refused here, not at signing.
                var own = await StampPictureImport.ReadAsync(file);
                if (closed) return;
                pictureInvalid.Visibility = own is null ? Visibility.Visible : Visibility.Collapsed;
                if (own is not null) { ownPicture = own; model.SetEmblem(own); model.SetShowsAppName(appLine.IsOn); Look(); }
            }
            // Cancelled or refused: the picture stays the one it was.
            ShowPicture(); Overlay();
        }
        async Task RenderAsync() {
            if (document is null) return;
            rendering=true;
            for (var pageIndex=0;pageIndex<document.PageCount;pageIndex++) {
                if (cancellationToken.IsCancellationRequested || completion.Task.IsCompleted) return;
                var index=pageIndex;
                using var page=document.GetPage((uint)index);
        var preview = new Canvas { Width = 500, Height = 480, Background = new SolidColorBrush(Colors.White) };
        var image = new Image(); pageImages.Add(image); preview.Children.Add(image);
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
                    preview.Width=Math.Min(width,height*pageRatio)*zoom;
                    preview.Height=preview.Width/pageRatio;
                    image.Width=preview.Width; image.Height=preview.Height;
                }
                pageLayouts.Add(LayoutPage); LayoutPage();
                using var stream=new InMemoryRandomAccessStream();
                await page.RenderToStreamAsync(stream,new PdfPageRenderOptions { DestinationWidth=1600 });
                var bitmap=new BitmapImage(); await bitmap.SetSourceAsync(stream); image.Source=bitmap;
                var badge=new TextBlock { HorizontalAlignment=HorizontalAlignment.Center, Margin=new Thickness(0,8,0,0) };
                var card=new StackPanel { HorizontalAlignment=HorizontalAlignment.Center }; card.Children.Add(preview); card.Children.Add(badge); previewColumn.Children.Add(card); pageCards.Add(card);
                overlays.Add(() => {
                    var visible=enabled.IsOn && model.Shows(index);
                    // The stamp of this page: at its own place, or at the one every page shares.
                    var place=model.PlaceOn(index);
                    stamp.Visibility=visible ? Visibility.Visible : Visibility.Collapsed;
                    stamp.Width=preview.Width*place.Width; stamp.Height=preview.Height*place.Height;
                    Canvas.SetLeft(stamp,preview.Width*place.X); Canvas.SetTop(stamp,preview.Height*place.Y);
                    for (var corner=0;corner<handles.Count;corner++) {
                        handles[corner].Visibility=stamp.Visibility;
                        Canvas.SetLeft(handles[corner],preview.Width*(place.X+(corner%2==1 ? place.Width : 0))-8);
                        Canvas.SetTop(handles[corner],preview.Height*(place.Y+(corner>=2 ? place.Height : 0))-8);
                    }
                    badge.Text=$"{(visible ? "✓  " : "")}{index+1} / {document.PageCount}";
                });
        void Move(Windows.Foundation.Point point)
        {
            if (!enabled.IsOn || rendering || resizing || preview.Width <= 0 || preview.Height <= 0) return;
            model.MoveTo(index, point.X / preview.Width, point.Y / preview.Height); Edited();
        }
        preview.PointerPressed += (_, e) => { if (e.OriginalSource is Thumb) return; preview.CapturePointer(e.Pointer); Move(e.GetCurrentPoint(preview).Position); };
        preview.PointerMoved += (_, e) => { if (e.GetCurrentPoint(preview).Properties.IsLeftButtonPressed) Move(e.GetCurrentPoint(preview).Position); };
        preview.PointerReleased += (_, e) => preview.ReleasePointerCapture(e.Pointer);

        for (var corner = 0; corner < 4; corner++) {
            var cornerIndex = corner; var start = model.PlaceOn(index); double dx=0,dy=0;
            var handle = new Thumb { Width=16, Height=16, Background=(Brush)Application.Current.Resources["AccentFillColorDefaultBrush"], BorderBrush=new SolidColorBrush(Colors.White), BorderThickness=new Thickness(2) };
            AutomationProperties.SetName(handle, Loc.Get("Stamp_Size"));
            // A drag resizes the stamp of this page, from the place it has when the drag begins.
            handle.DragStarted += (_, _) => { resizing=true; model.WorkOn(index); ShowScope(); start=model.PlaceOn(index); dx=0; dy=0; };
            handle.DragCompleted += (_, _) => resizing=false;
            handle.DragDelta += (_, e) => { dx+=e.HorizontalChange/preview.Width; dy+=e.VerticalChange/preview.Height; model.Resize(index,start,cornerIndex,dx,dy); Edited(); };
            handle.KeyDown += (_, e) => {
                if (e.Key is Windows.System.VirtualKey.Left or Windows.System.VirtualKey.Right) {
                    model.ResizeByKey(index,cornerIndex,e.Key==Windows.System.VirtualKey.Right); Edited(); e.Handled=true;
                }
            };
            handles.Add(handle); preview.Children.Add(handle);
        }
            }
            rendering=false; previewColumn.UpdateLayout(); ShowPage(); Overlay();
        }
        enabled.Toggled += (_,_) => Overlay();
        selected.Checked += (_,_) => Choose(StampScope.SelectedPage);
        all.Checked += (_,_) => Choose(StampScope.AllPages);
        chosen.Checked += (_,_) => Choose(StampScope.ChosenPages);
        pages.TextChanged += (_,_) => { if (syncing || pages.Text == model.Selection.PagesText) return; model.TypePages(pages.Text); Overlay(); };
        // On: every page takes the place of the page being worked on. Off: the pages stay where they are until one is moved.
        samePlace.Toggled += (_,_) => { if (samePlace.IsOn == model.SamePlace) return; model.SetSamePlace(samePlace.IsOn); Overlay(); };
        reason.Changed += value => { model.SetReason(value); Look(); };
        picture.SelectionChanged += async (_,_) => {
            if (syncing) return;
            pictureInvalid.Visibility = Visibility.Collapsed;
            if (picture.SelectedIndex < 0 || picture.SelectedIndex >= pictures.Count) return;
            switch (pictures[picture.SelectedIndex]) {
                case NoPicture: model.SetEmblem(PdfStampEmblem.None); break;
                case OwnFile:
                    // The file chosen last is offered again; without one the person chooses now.
                    var saved = ownPicture ?? await Task.Run(() => stamps.CustomPicture);
                    if (closed) return;
                    if (saved is null) { await ChoosePictureAsync(); return; }
                    ownPicture = saved; model.SetEmblem(saved);
                    break;
                case Ink:
                    // Drawn alone, for the card it was read from; the stamp stays where it is.
                    if (ink is not null) model.SetHandwriting(ink);
                    Look(); Overlay();
                    return;
                default: model.SetEmblem(PdfStampEmblem.CoatOfArms); break;
            }
            // Coming back from the handwritten signature, the app's line is what its switch says.
            model.SetShowsAppName(appLine.IsOn);
            Look(); Overlay();
        };
        choose.Click += async (_,_) => { pictureInvalid.Visibility = Visibility.Collapsed; await ChoosePictureAsync(); };
        appLine.Toggled += (_,_) => { if (model.Placement.ShowsAppName == appLine.IsOn) return; model.SetShowsAppName(appLine.IsOn); Look(); };
        ShowPicture(); ShowPage(); Overlay();
        if (!previewOnly) Look();
        using var registration = cancellationToken.Register(() => completion.TrySetResult(null));
        try
        {
            if (batch && !editor.Visible) editor.Activate();
            try
            {
                var bytes = review?.Pdf ?? await File.ReadAllBytesAsync(row.Path, cancellationToken);
                model.BindTo(bytes);
                // Preview the same private bytes bound to the placement, including provider-backed files.
                source = await StreamOf(bytes);
                document = await PdfDocument.LoadFromStreamAsync(source); model.PageCount = (int)document.PageCount;
                var sizes = await Task.Run(() => PdfStampDocument.PageSizes(bytes));
                if (sizes is not null && sizes.Count == model.PageCount) model.SetPages(sizes);
                else if (!previewOnly) error.Text = Loc.Get("Stamp_Unavailable");
                pagesInvalid.Text = Loc.Format("Stamp_PagesInvalid", model.PageCount);
                await RenderAsync();
            }
            catch (Exception e) when (!cancellationToken.IsCancellationRequested)
            {
                rendering=false; error.Text = e.Message; services.Diagnostics.ShownError(e); Overlay();
            }
            if (cancellationToken.IsCancellationRequested) return null;
            if (!batch) editor.Activate();
            // Nothing to approve by accident: the keyboard starts on the refusal.
            if (review is not null) cancel.Focus(FocusState.Programmatic);
            var target = await completion.Task;
            if (target is not null && !cancellationToken.IsCancellationRequested)
            {
                // Apply waits for a list that can be used, so a stamp that is on always has its pages.
                // Every page keeps the place it was given; a stamp on one page has one place.
                var stamp = enabled.IsOn ? model.Apply() : null;
                if (previewOnly) stamp = null;
                else if (enabled.IsOn && stamp is null) return null;
                row.Stamp = stamp;
                // What a client's request was signed with is not the person's last choice.
                if (stamp is not null && review is null)
                {
                    // The reason, the picture and the app's line are offered next time. A card's handwritten
                    // signature never is: StampPreferences keeps the reason alone of such a stamp.
                    stamps.Remember(stamp);
                    services.Settings.Save();
                }
                // The handwritten signature is placed on this document alone.
                if (queue.IsChecked == true && stamp?.IsHandwritten != true) onBatch?.Invoke(row.Stamp);
            }
            return target;
        }
        finally
        {
            closed = true;
            // A batch can visit a large PDF several times. Release all page bitmaps on navigation.
            if (batch)
            {
                foreach (var image in pageImages) image.Source = null;
                foreach (var stamp in stampImages) stamp.Source = null;
            }
            source?.Dispose();
        }
    }
}
