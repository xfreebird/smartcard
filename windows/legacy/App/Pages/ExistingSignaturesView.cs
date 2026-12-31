using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>
/// Who already signed the PDF that is about to be signed: one row for each signature, under the choices for the new
/// one. A row opens the details of that signature.
/// </summary>
internal static class ExistingSignaturesView
{
    internal static StackPanel Create(IReadOnlyList<VerificationReport> reports, byte[]? signer, bool all, Action showAll, Action<int> open)
    {
        var panel = new StackPanel { Margin = new Thickness(0, 8, 0, 0) };
        var line = Ui.Line();
        line.Margin = new Thickness(0, 0, 0, 8);
        panel.Children.Add(line);
        if (reports.Count == 0)
        {
            var none = Ui.Text(Get("file_no_signature"), 12, Ui.Muted);
            AutomationProperties.SetAutomationId(none, "SignExistingSignatures");
            panel.Children.Add(none);
            return panel;
        }
        var title = Ui.Text(Get("file_signatures_existing"), 12, Ui.Muted, bold: true);
        AutomationProperties.SetAutomationId(title, "SignExistingSignatures");
        var header = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 2), Children = { title } };
        if (reports.Count > 1)
        {
            AutomationProperties.SetName(title, title.Text + " " + reports.Count);
            header.Children.Add(new Border { Child = Ui.Text(reports.Count.ToString(), 11, Ui.Muted), Background = Ui.Pane,
                CornerRadius = new CornerRadius(8), Padding = new Thickness(7, 1, 7, 1), Margin = new Thickness(6, 0, 0, 0) });
        }
        panel.Children.Add(header);
        foreach (var index in ExistingSigners.Visible(reports, all)) panel.Children.Add(Row(reports[index], index, open));
        if (!all && reports.Count > ExistingSigners.ShownAtFirst)
        {
            var more = Ui.Button(Format("file_signatures_all", reports.Count), showAll);
            more.Background = Brushes.Transparent;
            more.BorderThickness = new Thickness(0);
            more.Foreground = Ui.Brand;
            more.Padding = new Thickness(6, 4, 6, 4);
            more.FontSize = 13;
            AutomationProperties.SetAutomationId(more, "SignExistingAll");
            panel.Children.Add(more);
        }
        if (ExistingSigners.Includes(signer, reports))
        {
            var icon = Ui.Icon("info", 14, Ui.Muted);
            icon.Margin = new Thickness(0, 0, 8, 0);
            var you = Ui.Text(Get("file_signed_by_you"), 12, Ui.Muted);
            AutomationProperties.SetAutomationId(you, "SignExistingYou");
            panel.Children.Add(new DockPanel { Margin = new Thickness(6, 4, 0, 0), Children = { icon, you } });
        }
        return panel;
    }

    private static Button Row(VerificationReport report, int index, Action<int> open)
    {
        var status = ExistingSigners.Status(report);
        var (symbol, tint, label) = report.VerificationIncomplete ? VerificationPage.IncompleteOutcome() : VerificationPage.Outcome(status);
        var verdict = Ui.Translate(label);
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        var spoken = new List<string> { verdict };
        void Line(string text, double size, Brush color)
        {
            var line = Ui.Text("", size, color);
            line.Text = CardDetailsView.Display(text); // never through the translation table
            if (words.Children.Count == 0) line.FontWeight = FontWeights.Medium;
            words.Children.Add(line);
            if (text != verdict) spoken.Add(line.Text);
        }
        Line(ExistingSigners.Name(report) ?? string.Format(Ui.Translate("Semnătura {0}"), index + 1), 14, Ui.Ink);
        if (status != Verdict.Valid) Line(verdict, 12, tint);
        if (ExistingSigners.Company(report) is { } company) Line(company, 12, Ui.Muted);
        if (ExistingSigners.Time(report) is { Length: > 0 } time) Line(VerificationPage.Time(time), 12, Ui.Muted);
        var mark = Ui.Icon(symbol, 18, tint);
        mark.Margin = new Thickness(0, 0, 12, 0);
        mark.VerticalAlignment = VerticalAlignment.Center;
        var row = Ui.Button("", () => open(index));
        row.Content = Ui.Row(new DockPanel { Children = { mark, words } }, Ui.Icon("next", 12, Ui.Muted));
        row.HorizontalAlignment = row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        row.Background = Brushes.Transparent;
        row.BorderThickness = new Thickness(0);
        row.Padding = new Thickness(6);
        row.MinHeight = 40;
        AutomationProperties.SetAutomationId(row, "SignExistingSigner" + (index + 1));
        AutomationProperties.SetName(row, string.Join(" · ", spoken));
        return row;
    }

    /// <summary>The same facts as in Verify, for one signature that was already checked.</summary>
    internal static void ShowDetails(Window owner, string path, VerificationReport report, int index)
    {
        var dialog = PhoneController.WindowFor(owner, string.Format(Ui.Translate("Semnătura {0}"), index + 1), "SignatureDetailsDialog", 640);
        dialog.MaxHeight = Math.Min(700, dialog.MaxHeight);
        var close = Ui.Button(Get("saved_close"), dialog.Close);
        close.IsCancel = true;
        AutomationProperties.SetAutomationId(close, "SignatureDetailsClose");
        var name = Ui.Text("", 15, bold: true);
        name.Text = CardDetailsView.Display(System.IO.Path.GetFileName(path));
        PhoneController.Content(dialog, new StackPanel { Children = { name, VerificationPage.Signature(report, index + 1) } }, close);
        dialog.ShowDialog();
    }
}
