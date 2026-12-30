using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.Mcp;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>One decision for the captured batch. A proposed stamp must be reviewed or removed.</summary>
internal static class McpReview
{
    internal static LegacySigningOptions[]? Show(Window owner, AppMcpJob job, IReadOnlyList<byte[]> pdfs,
        string folder, LegacyCardDetails signer, string method, AppPreferences preferences, CancellationToken token)
    {
        var area = SystemParameters.WorkArea;
        int count = job.Documents.Count;
        var title = count > 1 ? Format("automation_mcp_batch_title", count) : Get("automation_mcp_review_title");
        var dialog = new Window
        {
            Owner = owner, Title = "eSemnBun · MCP · " + title, Icon = owner.Icon,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false,
            Background = Ui.Canvas, Foreground = Ui.Ink, FontFamily = owner.FontFamily, FontSize = 14,
            Width = Math.Min(920, area.Width), Height = Math.Min(780, area.Height),
            MinWidth = Math.Min(620, area.Width), MinHeight = Math.Min(480, area.Height),
            UseLayoutRounding = true
        };
        AutomationProperties.SetAutomationId(dialog, "McpReviewDialog");
        var options = job.Documents.Select(document => new LegacySigningOptions(
            Stamp: document.Stamp is not { } stamp ? null : stamp with
            {
                Emblem = preferences.StampEmblem == "none" ? PdfStampEmblem.None : PdfStampEmblem.CoatOfArms,
                Language = PdfStampText.FromLocale(preferences.StampLanguage),
                ShowsAppName = preferences.ShowAppName, Reason = null
            })).ToArray();
        var rendered = new bool[count];
        var stampAccepted = options.Select(option => option.Stamp == null).ToArray();
        var display = new Border { Background = Ui.Pane, CornerRadius = new CornerRadius(8), Padding = new Thickness(6) };
        var name = Ui.Text("", 16, bold: true);
        var details = Ui.Text("", 12, Ui.Muted);
        details.FontFamily = new FontFamily("Consolas");
        var position = Ui.Text("", 13, Ui.Muted);
        var stampStatus = Ui.Text("", 13, Ui.Muted);
        int index = 0;
        PdfPreview? preview = null;
        var cancel = Ui.Button(Get("Action_Cancel"), () => dialog.DialogResult = false);
        cancel.IsCancel = true;
        var approve = Ui.Button(count == 1 ? Get("Action_Sign") : Format("automation_mcp_batch_approve", count),
            Approve, primary: true);
        // These click handlers refresh one another. All four are assigned before Open(0).
        Button previous = null!, next = null!, edit = null!, remove = null!;
        previous = Ui.Button(Get("automation_mcp_batch_previous"), () => Open(index - 1));
        next = Ui.Button(Get("automation_mcp_batch_next"), () => Open(index + 1));
        edit = Ui.Button(Get("Stamp_Title"), EditStamp);
        remove = Ui.Button(T("Fără ștampilă", "Remove stamp", "Убрать штамп"), () =>
        {
            options[index] = options[index] with { Stamp = null, Reason = null };
            stampAccepted[index] = true;
            Refresh();
        });
        AutomationProperties.SetAutomationId(approve, "McpApprove");
        AutomationProperties.SetAutomationId(edit, "McpStamp");
        AutomationProperties.SetAutomationId(name, "McpFileName");
        AutomationProperties.SetAutomationId(details, "McpFingerprints");

        bool Ready() => !token.IsCancellationRequested && job.Authorized && preview?.IsReady == true &&
            rendered.All(value => value) && stampAccepted.All(value => value);

        void Approve()
        {
            if (Ready()) dialog.DialogResult = true;
        }

        void Refresh()
        {
            previous.IsEnabled = index > 0;
            next.IsEnabled = index + 1 < count;
            var hasStamp = options[index].Stamp != null;
            edit.Visibility = remove.Visibility = hasStamp ? Visibility.Visible : Visibility.Collapsed;
            edit.IsEnabled = preview?.IsReady == true;
            stampStatus.Foreground = stampAccepted[index] ? Ui.Muted : Ui.Warning;
            stampStatus.Text = !hasStamp ? Get("file_stamp_off") : stampAccepted[index] ? Get("Stamp_Title") :
                T("Verifică sau elimină ștampila.", "Review or remove the stamp.", "Проверьте или уберите штамп.");
            approve.IsEnabled = Ready();
        }

        void EditStamp()
        {
            if (token.IsCancellationRequested || !job.Authorized) return;
            var result = DocumentOptionsWindow.EditSnapshot(dialog, job.Documents[index].FileName,
                pdfs[index], options[index], preferences, token);
            if (result == null) return;
            options[index] = result;
            stampAccepted[index] = true;
            Refresh();
        }

        void Open(int number)
        {
            index = number;
            var item = job.Documents[index];
            name.Text = item.FileName;
            position.Text = Format("automation_mcp_batch_document", index + 1, count);
            details.Text = Get("automation_mcp_file_hash") + "\n" + item.Hash + "\n" +
                Get("automation_mcp_cert_hash") + "\n" + MoldSign.Desktop.CertificateFingerprint.Full(signer.Sha256) + "\n" + CardDetailsView.Display(folder);
            var current = new PdfPreview(pdfs[index]) { PageIndex = options[index].Stamp?.Page ?? 0 };
            preview = current;
            current.StateChanged += (_, _) =>
            {
                if (preview != current) return;
                rendered[index] = current.IsReady;
                Refresh();
            };
            display.Child = current;
            Refresh();
        }

        var header = Ui.Stack(
            Ui.Row(Ui.Text(Format("automation_mcp_from", job.Client.Name), 17, bold: true), Ui.Chip("MCP · PAdES-T")),
            Ui.Text(Format("automation_mcp_sign_as", CardDetailsView.Display(signer.SigningHolder)) +
                " · " + CardDetailsView.Display(method), 14),
            Ui.Text(Get(count == 1 ? "automation_mcp_review" : "automation_mcp_batch_review"), 13, Ui.Muted),
            Ui.Row(name, position),
            new Expander { Header = Get("automation_mcp_hashes"), Content = details, Foreground = Ui.Ink });
        var scroll = new ScrollViewer
        {
            Content = header, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = Math.Min(225, area.Height * 0.33),
            Margin = new Thickness(0, 0, 0, 12)
        };
        if (count == 1) previous.Visibility = next.Visibility = position.Visibility = Visibility.Collapsed;
        var controls = new WrapPanel { Children = { previous, next, edit, remove, stampStatus } };
        foreach (FrameworkElement item in controls.Children) item.Margin = new Thickness(0, 6, 8, 6);
        var footer = new StackPanel
        {
            Children = { controls, Ui.Row(cancel, approve) },
            Margin = new Thickness(0, 6, 0, 0)
        };
        DockPanel.SetDock(scroll, Dock.Top);
        DockPanel.SetDock(footer, Dock.Bottom);
        dialog.Content = new DockPanel { Margin = new Thickness(18), Children = { scroll, footer, display } };
        Open(0);

        using var stop = token.Register(() => dialog.Dispatcher.BeginInvoke(new Action(() =>
        {
            if (dialog.IsVisible) dialog.DialogResult = false;
        })));
        token.ThrowIfCancellationRequested();
        return dialog.ShowDialog() == true && !token.IsCancellationRequested && job.Authorized ? options : null;
    }

    internal static Task<byte[]?> WaitForPhone(Window owner, AppMcpJob job, LegacyMcpSigning approved, LegacyPhoneSigner phone)
    {
        using var stop = new CancellationTokenSource();
        // Either party can cancel before dispatch. Once running, SignPhone handles client
        // withdrawal separately from the owner's stop request after handset approval.
        using var queued = CancellationTokenSource.CreateLinkedTokenSource(stop.Token, job.Withdrawn);
        var dialog = new Window
        {
            Owner = owner, Icon = owner.Icon, ShowInTaskbar = false, Title = "eSemnBun · MCP",
            WindowStartupLocation = WindowStartupLocation.CenterOwner, SizeToContent = SizeToContent.Height,
            Width = Math.Min(440, SystemParameters.WorkArea.Width), ResizeMode = ResizeMode.NoResize,
            FontFamily = owner.FontFamily, FontSize = 14, Background = Ui.Canvas, Foreground = Ui.Ink
        };
        AutomationProperties.SetAutomationId(dialog, "McpPhoneApproval");
        var status = Ui.Text(PhoneController.Stage(null), 15, Ui.Brand);
        Button cancel = null!;
        cancel = Ui.Button(Get("Action_Cancel"), Stop);
        AutomationProperties.SetAutomationId(cancel, "McpCancelPhone");
        var panel = Ui.Stack(Ui.Text(Format("automation_mcp_from", job.Client.Name), 17, bold: true), status, cancel);
        panel.Margin = new Thickness(20);
        dialog.Content = panel;

        void Stop()
        {
            if (stop.IsCancellationRequested) return;
            cancel.IsEnabled = false;
            status.Text = T("Se oprește…", "Stopping…", "Остановка…");
            stop.Cancel();
        }

        void Stage(PhoneSignerStage? stage)
        {
            if (stage == null || dialog.Dispatcher.HasShutdownStarted) return;
            dialog.Dispatcher.BeginInvoke(new Action(() =>
            {
                if (dialog.IsVisible && !stop.IsCancellationRequested) status.Text = PhoneController.Stage(stage, phone.Session.Announcement.Token);
            }));
        }

        Task<byte[]?>? result = null;
        dialog.Closing += (_, e) =>
        {
            if (result?.IsCompleted == true) return;
            e.Cancel = true;
            Stop();
        };
        dialog.ContentRendered += async (_, _) =>
        {
            if (result != null) return;
            result = Task.Run(() => approved.SignPhone(phone, Stage, stop.Token), queued.Token);
            // The worker propagates the actual outcome to the service, including a
            // signature that finished while the owner was closing the window.
            await Task.WhenAny(result);
            if (dialog.IsVisible) dialog.Close();
        };
        dialog.ShowDialog();
        return result ?? throw new OperationCanceledException();
    }
}
