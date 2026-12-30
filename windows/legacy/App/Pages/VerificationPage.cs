using System.Globalization;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;
using MoldSign.Core;

namespace MoldSign.Legacy;

internal sealed class VerificationPage : StackPanel
{
    private sealed class Document(string path)
    {
        internal string Path { get; } = path;
        internal List<string> Originals { get; } = [];
        internal Border Row { get; } = new() { Margin = new Thickness(0, 16, 0, 0) };
        internal int Version { get; set; }
    }

    private readonly Dictionary<string, Document> _files = new(StringComparer.OrdinalIgnoreCase);
    private readonly StackPanel _results = new();
    private readonly TextBlock _notice = Ui.Text("", 13, Ui.Danger);
    private readonly Grid _drop;
    private readonly Grid _compact;
    private readonly Action<string, IReadOnlyList<VerificationReport>>? _verified;
    private readonly SemaphoreSlim _worker = new(1, 1);
    private readonly Func<bool, string[]?>? _chooseFiles;

    internal VerificationPage(Action<string, IReadOnlyList<VerificationReport>>? verified = null,
        Func<bool, string[]?>? chooseFiles = null)
    {
        _verified = verified;
        _chooseFiles = chooseFiles;
        var clear = Ui.Button("Șterge rezultatele", Clear);
        AutomationProperties.SetAutomationId(clear, "VerifyClearResults");
        _drop = Ui.DropZone("Trage documentele aici", "Alege un PDF semnat sau o semnătură XML. Pentru o semnătură separată, adaugă și documentele originale.", "Alege fișiere…",
            async () => await ChooseAsync(), OpenFiles);
        _compact = Ui.Row(Ui.DropZone("Trage aici alte documente", "", "Alege fișiere…", async () => await ChooseAsync(), OpenFiles, compact: true), clear);
        _notice.Margin = new Thickness(0, 10, 0, 0);
        Children.Add(_drop);
        Children.Add(_compact);
        Children.Add(_notice);
        Children.Add(_results);
        Clear();
    }

    private void Clear()
    {
        _files.Clear();
        _results.Children.Clear();
        _compact.Visibility = _notice.Visibility = Visibility.Collapsed;
        _drop.Visibility = Visibility.Visible;
    }

    private void Notify(string message)
    {
        _notice.Text = TextCatalog.Translate(message);
        _notice.Visibility = Visibility.Visible;
    }

    private static string Local(string ro, string en, string ru) =>
        TextCatalog.LanguageCode switch { "en" => en, "ru" => ru, _ => ro };

    private void OpenError() => Notify(Local("Fișierul selectat nu poate fi deschis.",
        "Unable to open the selected file.", "Не удалось открыть выбранный файл."));

    private static bool LocalPath(string path) =>
        path.Length > 3 && path[1] == ':' && path[2] == '\\' && path.IndexOf(':', 2) < 0;

    // Never follow a URI from a signature. Every original belongs to one specific XML and
    // must come from an explicit selection, even when its name matches a file in the queue.
    private async Task ChooseAsync(Document? xml = null)
    {
        _notice.Visibility = Visibility.Collapsed;
        var picker = new OpenFileDialog
        {
            Multiselect = true, CheckFileExists = true, AddExtension = false, RestoreDirectory = true,
            Title = xml is null
                ? Local("Alege fișiere pentru verificare", "Choose files to verify", "Выберите файлы для проверки")
                : Local("Alege documentele originale", "Choose the original files", "Выберите исходные документы"),
            Filter = xml is null ? "PDF, XML|*.pdf;*.xml" : Local("Toate fișierele", "All files", "Все файлы") + "|*.*"
        };
        try
        {
            var paths = _chooseFiles != null ? _chooseFiles(xml != null) :
                picker.ShowDialog(Window.GetWindow(this)) == true ? picker.FileNames : null;
            if (paths == null) return;
            if (xml is null) { OpenFiles(paths); return; }
            var next = xml.Originals.Concat(paths.Select(Path.GetFullPath)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
            if (!next.All(LocalPath)) { OpenError(); return; }
            if (next.Contains(xml.Path, StringComparer.OrdinalIgnoreCase) ||
                next.GroupBy(p => Path.GetFileName(p), StringComparer.OrdinalIgnoreCase).Any(g => g.Count() > 1))
            {
                Notify(Local("Alege documentele originale cu nume distincte, fără fișierul semnăturii.",
                    "Choose originals with distinct names and exclude the signature file.",
                    "Выберите исходные документы с разными именами, исключая файл подписи."));
                return;
            }
            xml.Originals.Clear();
            xml.Originals.AddRange(next);
            await VerifyAsync(xml);
        }
        catch (Exception) { OpenError(); }
    }

    public void OpenFiles(IEnumerable<string> paths)
    {
        _notice.Visibility = Visibility.Collapsed;
        foreach (var input in paths.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            string path;
            try { path = Path.GetFullPath(input); }
            catch (Exception) { OpenError(); continue; }
            if (!LocalPath(path) || Path.GetExtension(path).ToLowerInvariant() is not (".pdf" or ".xml"))
            {
                Notify(Local("Alege un PDF sau o semnătură XML de pe disc. Adaugă originalele la semnătura XML corespunzătoare.",
                    "Choose a local PDF or XML signature. Add originals to the corresponding XML signature.",
                    "Выберите локальный PDF или XML-подпись. Добавьте исходные файлы к соответствующей XML-подписи."));
                continue;
            }
            if (!_files.TryGetValue(path, out var file))
            {
                file = new Document(path);
                _files.Add(path, file);
                _results.Children.Add(file.Row);
                _drop.Visibility = Visibility.Collapsed;
                _compact.Visibility = Visibility.Visible;
            }
            // Enqueue every row immediately, including duplicate submissions from a later drop.
            // VerifyAsync owns error reporting and serializes the bounded validation work.
            _ = VerifyAsync(file);
        }
    }

    private void Remove(Document file)
    {
        _files.Remove(file.Path);
        _results.Children.Remove(file.Row);
        if (_files.Count == 0) Clear();
    }

    // Bound memory to one active validator. Ignore late results after removal, replacement or clear.
    private async Task VerifyAsync(Document file)
    {
        var version = ++file.Version;
        bool Current() => version == file.Version && _files.TryGetValue(file.Path, out var current) && current == file;
        var originals = file.Originals.ToArray();
        var acquired = false;
        try
        {
            Show(file, "time", Ui.Muted, Ui.Text("Se verifică…", 13, Ui.Muted));
            await _worker.WaitAsync();
            acquired = true;
            if (!Current()) return;
            var reports = await Task.Run(() => LegacyVerification.VerifyFile(file.Path, originals));
            if (!Current()) return;
            var incomplete = reports.Any(report => report.VerificationIncomplete);
            // The core remains fail-closed. Only a completed report can establish
            // an Invalid presentation; a processing limit is no RSA/integrity finding.
            var invalid = reports.Any(report => !report.VerificationIncomplete && report.Verdict == Verdict.Invalid);
            var (icon, color, label) = incomplete && !invalid ? IncompleteOutcome() : Outcome(Validator.OverallVerdict(reports));
            var status = Ui.Text(label, 17, color, true);
            AutomationProperties.SetAutomationId(status, "VerificationOutcome");
            var count = incomplete
                ? string.Format(Local("Rezultate: {0}", "Results: {0}", "Результатов: {0}"), reports.Count)
                : string.Format(TextCatalog.Translate("Semnături: {0}"), reports.Count);
            var statusContent = new StackPanel { Children = { Ui.Row(status, Ui.Text(count, 13, Ui.Muted)) } };
            if (incomplete && invalid)
            {
                var warning = Ui.Text(IncompleteOutcome().Label, 13, Ui.Warning);
                warning.Margin = new Thickness(0, 6, 0, 0);
                AutomationProperties.SetAutomationId(warning, "VerificationIncompleteWarning");
                statusContent.Children.Add(warning);
            }
            Show(file, icon, color, statusContent, reports);
            // History gets the entire result, including unsigned documents.
            try { _verified?.Invoke(file.Path, reports); }
            catch (Exception)
            {
                Notify(Local("Rezultatul nu a fost salvat în istoric.", "The result could not be saved in history.",
                    "Не удалось сохранить результат в истории."));
            }
        }
        catch (Exception)
        {
            if (Current())
            {
                var missing = new[] { file.Path }.Concat(originals).FirstOrDefault(path => !File.Exists(path));
                Show(file, "warning", Ui.Danger, Ui.Text(missing == null
                    ? Local("Documentul nu a putut fi citit sau verificat. Locația sa este afișată mai sus.",
                        "The document could not be read or verified. Its location is shown above.",
                        "Не удалось прочитать или проверить документ. Его путь указан выше.")
                    : DocumentFileActions.UnavailableMessage(missing), 13, Ui.Danger));
            }
        }
        finally { if (acquired) _worker.Release(); }
    }

    private void Launch(string path, bool reveal) => DocumentFileActions.Open(path, reveal, Notify);

    private void Show(Document file, string icon, Brush color, UIElement status,
        IReadOnlyList<VerificationReport>? reports = null)
    {
        var mark = Ui.Icon(icon, 22, color);
        mark.Margin = new Thickness(0, 0, 12, 0);
        var title = Ui.Text("", 15, bold: true);
        title.Text = Display(Path.GetFileName(file.Path));
        title.ToolTip = file.Path;
        title.TextTrimming = TextTrimming.None;
        title.TextWrapping = TextWrapping.Wrap;
        AutomationProperties.SetAutomationId(title, "VerificationFileName");
        var location = Ui.Text("", 12, Ui.Muted);
        location.Text = Local("Locație: ", "Location: ", "Расположение: ") + Display(file.Path);
        location.Margin = new Thickness(0, 4, 0, 0);
        AutomationProperties.SetAutomationId(location, "VerificationFilePath");
        AutomationProperties.SetName(location, location.Text);
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        actions.Children.Add(Ui.IconButton("open", "Deschide", () => Launch(file.Path, false)));
        actions.Children.Add(Ui.IconButton("folder", "Arată în Explorer", () => Launch(file.Path, true)));
        actions.Children.Add(Ui.IconButton("refresh", "Verifică", async () => await VerifyAsync(file)));
        actions.Children.Add(Ui.IconButton("remove", "Elimină fișierul", () => Remove(file)));
        var heading = Ui.Row(new DockPanel
        {
            Children = { mark, new StackPanel { Children = { title, location } } }
        }, actions);
        var content = Ui.Stack(heading, status);
        if (file.Path.EndsWith(".xml", StringComparison.OrdinalIgnoreCase))
        {
            var refs = new StackPanel { Margin = new Thickness(0, 12, 0, 0) };
            refs.Children.Add(Ui.Text("Pentru o semnătură detașată, adaugă documentele originale pentru verificarea integrității.", 13, Ui.Muted));
            var missing = reports?.SelectMany(r => r.MissingDetachedReferences).Distinct(StringComparer.Ordinal).ToArray();
            if (missing is { Length: > 0 })
                refs.Children.Add(Ui.Text(Local("Lipsesc", "Missing files", "Отсутствуют") + " · " +
                    string.Join(", ", missing.Select(Display)), 13, Ui.Warning, true));
            foreach (var original in file.Originals)
            {
                var remove = Ui.IconButton("remove", "Elimină fișierul", async () => { file.Originals.Remove(original); await VerifyAsync(file); });
                var name = Ui.Text("", 13);
                name.Text = Display(Path.GetFileName(original));
                name.ToolTip = original;
                var originalLocation = Ui.Text("", 12, Ui.Muted);
                originalLocation.Text = Display(original);
                originalLocation.Margin = new Thickness(0, 3, 0, 0);
                AutomationProperties.SetAutomationId(originalLocation, "VerificationOriginalPath");
                refs.Children.Add(Ui.Row(new StackPanel { Children = { name, originalLocation } }, remove));
            }
            var choose = Ui.Button("Alege documentele semnate…", async () => await ChooseAsync(file));
            choose.Margin = new Thickness(0, 8, 0, 0);
            refs.Children.Add(choose);
            content.Children.Add(refs);
        }
        if (reports is not null)
            for (var i = 0; i < reports.Count; i++) content.Children.Add(Signature(reports[i], i + 1));
        file.Row.Child = Ui.Card(content);
    }

    internal static (string Icon, Brush Color, string Label) Outcome(Verdict? verdict) => verdict switch
    {
        Verdict.Valid => ("check", Ui.Success, "Semnătură validă"),
        Verdict.Invalid => ("close", Ui.Danger, "Semnătură invalidă"),
        Verdict.Indeterminate => ("warning", Ui.Warning, "Nu poate fi confirmată"),
        _ => ("info", Ui.Muted, "Nu s-au găsit semnături")
    };

    internal static (string Icon, Brush Color, string Label) IncompleteOutcome() =>
        ("warning", Ui.Warning, Local("Verificarea nu a putut fi finalizată",
            "Verification could not complete", "Не удалось завершить проверку"));

    private static string Display(string value) => new(value.Replace('\n', ' ').Where(c =>
        !char.IsControl(c) && char.GetUnicodeCategory(c) != UnicodeCategory.Format).ToArray());

    internal static string Time(string value) =>
        DateTimeOffset.TryParse(value, CultureInfo.InvariantCulture, DateTimeStyles.None, out var instant)
            ? instant.ToLocalTime().ToString("G", CultureInfo.CurrentCulture) : value;

    private static string FormatName(string kind) => TextCatalog.Translate(kind switch
    {
        "PAdES-B-T" or "PAdES-T" => "PDF cu marcă temporală",
        "PAdES" or "PAdES-B-B" => "Semnătură PDF",
        "XAdES" or "XAdES-BES" => "Semnătură XML",
        "XAdES-T" => "XML cu marcă temporală",
        "XAdES-C" => "XML cu date de validare",
        _ => kind
    });

    internal static Border Signature(VerificationReport report, int index)
    {
        if (report.VerificationIncomplete) return IncompleteSignature(report, index);
        var panel = new StackPanel();
        var number = string.Format(TextCatalog.Translate("Semnătura {0}"), index);
        var (_, color, label) = Outcome(report.Verdict);
        panel.Children.Add(Ui.Row(Ui.Text(number + " · " + FormatName(report.Kind), 15, bold: true),
            Ui.Chip(string.IsNullOrEmpty(report.Level) ? report.Kind : report.Level)));
        panel.Children.Add(Ui.Text(label, 13, color, true));
        panel.Children.Add(Field("Semnatar", report.Signer));
        if (report.SignerIDNP is { } idnp) panel.Children.Add(Field("IDNP", idnp));
        panel.Children.Add(Field("Semnat la", Time(report.SigningTime)));
        panel.Children.Add(Field("Marcă temporală", report.TimestampTime is { } time
            ? Time(time) : TextCatalog.Translate(report.TimestampImprintValid is null ? "Fără marcă temporală" : "Nedisponibil")));
        if (report.Level.Length > 0) panel.Children.Add(Field("Nivel", FormatName(report.Level)));

        void Check(string title, bool ok, string good, string bad, bool warn = false)
        {
            var symbol = Ui.Icon(ok ? "check" : warn ? "warning" : "close", 17, ok ? Ui.Success : warn ? Ui.Warning : Ui.Danger);
            symbol.Margin = new Thickness(0, 0, 10, 0);
            var lines = new StackPanel();
            lines.Children.Add(Ui.Text(title, 13, bold: true));
            lines.Children.Add(Ui.Text(ok ? good : bad, 13, Ui.Muted));
            panel.Children.Add(new DockPanel { Margin = new Thickness(0, 12, 0, 0), Children = { symbol, lines } });
        }
        Check("Integritatea documentului", report.ContentIntact, "Conținutul verificat corespunde celui semnat.",
            "Conținutul diferă sau lipsesc documentele originale ale semnăturii detașate.");
        Check("Semnătura criptografică", report.SignatureValid, "Semnătura RSA corespunde certificatului.",
            "Semnătura criptografică nu a putut fi confirmată.");
        Check("Lanț de încredere", report.ChainTrusted, "Lanțul certificatului este valid până la mdtrustca.",
            "Lanț necunoscut, incomplet sau certificat expirat.", warn: true);
        if (report.TimestampImprintValid is { } imprint)
            Check("Amprenta mărcii temporale", imprint, "Marca temporală acoperă această semnătură.",
                "Amprenta mărcii temporale nu corespunde semnăturii.");

        var limits = new StackPanel();
        limits.Children.Add(Ui.Text("Limitele verificării offline", 13, bold: true));
        if (report.TimestampImprintValid.HasValue && !report.TimestampSignatureValidated)
            limits.Children.Add(Ui.Text("Semnătura TSA și lanțul său de încredere nu au fost verificate.", 13, Ui.Muted));
        if (!report.RevocationValidated)
            limits.Children.Add(Ui.Text("Starea de revocare nu a fost verificată.", 13, Ui.Muted));
        if (limits.Children.Count > 1)
            panel.Children.Add(new Border { Background = Ui.Pane, Padding = new Thickness(12), CornerRadius = new CornerRadius(8),
                Margin = new Thickness(0, 12, 0, 6), Child = limits });

        panel.Children.Add(Disclosure("Detalii certificat", "VerifyCertificateDetails", () =>
            report.CertificateDetails.Select(field => Field(CertificateLabel(field.Key),
                field.Key == "SHA-256 fingerprint" ? MoldSign.Desktop.CertificateFingerprint.Full(field.Value) : field.Value))));
        panel.Children.Add(Disclosure("Detalii tehnice", "VerifyTechnicalDetails", () =>
        [
            Field("Format", report.Kind), Field("Identificator", report.Name), Field("Nivel", report.Level),
            Field("Semnat la", report.SigningTime), Field("Marcă temporală", report.TimestampTime ?? ""),
            Field("Semnătura și lanțul TSA", Checked(report.TimestampSignatureValidated)),
            Field("Revocare (CRL / OCSP)", Checked(report.RevocationValidated))
        ]));
        return new Border { BorderBrush = Ui.Stroke, BorderThickness = new Thickness(0, 1, 0, 0),
            Margin = new Thickness(0, 14, 0, 0), Padding = new Thickness(0, 14, 0, 0), Child = panel };
    }

    private static Border IncompleteSignature(VerificationReport report, int index)
    {
        var panel = new StackPanel();
        var title = string.Format(Local("Rezultatul verificării {0}", "Verification result {0}",
            "Результат проверки {0}"), index);
        var format = report.Kind switch { "PAdES" => "PDF", "XAdES" => "XML", _ => TextCatalog.Translate("Document") };
        panel.Children.Add(Ui.Row(Ui.Text(title, 15, bold: true), Ui.Chip(format)));
        var status = Ui.Text(IncompleteOutcome().Label, 13, Ui.Warning, true);
        AutomationProperties.SetAutomationId(status, "VerificationIncompleteResult");
        panel.Children.Add(status);
        panel.Children.Add(Ui.Text(Local(
            "Documentul a atins limita de procesare sigură. Nu este disponibilă o concluzie completă pentru acest rezultat.",
            "The document reached the safe processing limit. A complete conclusion is unavailable for this result.",
            "Документ достиг безопасного предела обработки. Полный вывод по этому результату недоступен."), 13, Ui.Muted));
        return new Border
        {
            BorderBrush = Ui.Stroke, BorderThickness = new Thickness(0, 1, 0, 0),
            Margin = new Thickness(0, 14, 0, 0), Padding = new Thickness(0, 14, 0, 0), Child = panel
        };
    }

    private static string Checked(bool yes) => TextCatalog.Translate(yes ? "Verificat" : "Nu a fost verificat");

    private static Expander Disclosure(string label, string id, Func<IEnumerable<Grid>> fields)
    {
        var title = TextCatalog.Translate(label);
        var expander = new Expander { Header = Ui.Text(title, 14, bold: true), HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Foreground = Ui.Ink, Margin = new Thickness(0, 8, 0, 0) };
        AutomationProperties.SetName(expander, title);
        AutomationProperties.SetAutomationId(expander, id);
        expander.Expanded += (_, _) =>
        {
            if (expander.Content != null) return;
            var content = new StackPanel();
            foreach (var row in fields()) content.Children.Add(row);
            if (content.Children.Count == 0) content.Children.Add(Ui.Text("Nedisponibil", 13, Ui.Muted));
            expander.Content = content;
        };
        return expander;
    }

    private static Grid Field(string label, string value)
    {
        var row = new Grid { Margin = new Thickness(0, 6, 0, 0) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(3, GridUnitType.Star) });
        row.Children.Add(Ui.Text(label, 13, Ui.Muted));
        var detail = new TextBox
        {
            Text = string.IsNullOrWhiteSpace(value) ? TextCatalog.Translate("Nedisponibil") : Display(value),
            IsReadOnly = true, TextWrapping = TextWrapping.Wrap, BorderThickness = new Thickness(0),
            Padding = new Thickness(6, 0, 0, 0), Background = Brushes.Transparent, Foreground = Ui.Ink, FontSize = 13
        };
        AutomationProperties.SetName(detail, TextCatalog.Translate(label));
        Grid.SetColumn(detail, 1);
        row.Children.Add(detail);
        return row;
    }

    private static string CertificateLabel(string key) => string.Join(" · ", key.Split([" · "], StringSplitOptions.None)
        .Select(part => TextCatalog.Translate(part switch
        {
            "Subject" => "Titular", "Issuer" => "Emitent", "Name" => "Nume", "Country" => "Țară",
            "City" => "Localitate", "Region" => "Regiune", "Organization" => "Organizație",
            "Personal identifier" => "Identificator personal", "Organization identifier" => "Identificator organizație",
            "Telephone" => "Telefon", "Department" => "Departament", "Serial number" => "Număr de serie",
            "Valid from" => "Valabil de la", "Valid until" => "Valabil până la", "SHA-256 fingerprint" => "Amprentă SHA-256",
            "Public key" => "Cheie publică", "Certificate signature algorithm" => "Algoritmul semnăturii certificatului",
            "CRL Distribution Points" => "Liste de revocare", "Authority Information Access" => "Informații despre autoritate",
            "Subject Alternative Name" => "Nume alternative", "Certificate Policies" => "Politici de certificare",
            "Subject Key Identifier" => "Identificatorul cheii titularului", "Authority Key Identifier" => "Identificatorul cheii autorității",
            "Key Usage" => "Utilizarea cheii", "Enhanced Key Usage" or "Extended Key Usage" => "Utilizarea extinsă a cheii",
            "Basic Constraints" => "Constrângeri de bază", "Extension" => "Extensie",
            _ => part
        })));
}
