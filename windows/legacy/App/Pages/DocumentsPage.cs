using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using MoldSign.Core;

namespace MoldSign.Legacy;

internal sealed class DocumentsPage : StackPanel
{
    private const int PageSize = 25;
    private readonly DocumentHistory _store;
    private readonly Action<string> _verify;
    private readonly Action<string>? _protect;
    private readonly RadioButton _saved = Tab("Documente semnate", "SignedFilter");
    private readonly RadioButton _history = Tab("Istoric", "HistoryFilter");
    private readonly StackPanel _rows = new();
    private readonly Button _clear;
    private readonly TextBlock _notice = Ui.Text("", 13, Ui.Danger);
    private IReadOnlyList<DocumentEntry> _entries = [];
    private int _page;
    private static string RemoveLabel => TextCatalog.T("Elimină din listă", "Remove from list", "Убрать из списка");

    internal DocumentsPage(DocumentHistory store, Action<string> verify, Action<string>? protect = null)
    {
        _store = store;
        _verify = verify;
        _protect = protect;
        _clear = Ui.IconButton("trash", "Golește lista", ClearHistory);
        AutomationProperties.SetAutomationId(_clear, "ClearDocuments");
        _saved.IsChecked = true;
        _history.Margin = new Thickness(6, 0, 0, 0);
        var filters = new WrapPanel { Children = { _saved, _history } };
        AutomationProperties.SetAutomationId(filters, "DocumentFilter");
        var tools = new StackPanel { Orientation = Orientation.Horizontal };
        if (protect != null)
        {
            // No initial selection opens the same picker as a per-document action.
            var button = Ui.Button(TextCatalog.Get("protect_title"), () => protect(string.Empty));
            button.Margin = new Thickness(0, 0, 8, 0);
            AutomationProperties.SetAutomationId(button, "DocumentsActions");
            tools.Children.Add(button);
        }
        tools.Children.Add(_clear);
        Children.Add(Ui.Row(filters, tools));
        _notice.Margin = new Thickness(0, 12, 0, 0);
        _notice.Visibility = Visibility.Collapsed;
        Children.Add(_notice);
        Children.Add(_rows);
        _saved.Checked += (_, _) => Refresh();
        _history.Checked += (_, _) => Refresh();
        Loaded += (_, _) => Refresh();
    }

    private static RadioButton Tab(string label, string id)
    {
        var tab = new RadioButton
        {
            Content = Ui.Translate(label), Template = Ui.Standard,
            Padding = new Thickness(14, 6, 14, 6), BorderThickness = new Thickness(1),
            HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center, MinHeight = 34, FontSize = 14
        };
        AutomationProperties.SetAutomationId(tab, id);
        AutomationProperties.SetName(tab, Ui.Translate(label));
        return tab;
    }

    internal void Refresh()
    {
        foreach (var tab in new[] { _saved, _history })
        {
            var selected = tab.IsChecked == true;
            tab.Background = selected ? Ui.BrandSoft : Ui.Surface;
            tab.Foreground = selected ? Ui.Brand : Ui.Ink;
            tab.BorderBrush = selected ? Ui.Brand : Ui.Stroke;
            tab.FontWeight = selected ? FontWeights.SemiBold : FontWeights.Normal;
        }
        _notice.Visibility = Visibility.Collapsed;
        _clear.Visibility = _history.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        if (!_store.TryRead(_saved.IsChecked == true, out _entries))
        {
            _rows.Children.Clear();
            _clear.IsEnabled = false;
            Notify(TextCatalog.T("Lista de documente nu poate fi citită.", "Cannot read the document list.", "Не удалось прочитать список документов."));
            return;
        }
        _clear.IsEnabled = _entries.Count > 0;
        ShowPage(0);
    }

    private void ShowPage(int page)
    {
        _rows.Children.Clear();
        _page = page;
        if (_entries.Count == 0)
        {
            var saved = _saved.IsChecked == true;
            var icon = Ui.Icon(saved ? "folder" : "time", 32, Ui.Muted);
            var text = Ui.Text(saved ? "Niciun document salvat încă" : "Nicio activitate încă", 14, Ui.Muted);
            text.TextAlignment = TextAlignment.Center;
            var empty = Ui.Stack(icon, text);
            empty.Margin = new Thickness(16, 64, 16, 16);
            _rows.Children.Add(empty);
            return;
        }
        if (_entries.Count > PageSize)
        {
            var previous = Ui.IconButton("back", "Pagina precedentă", () => ShowPage(_page - 1));
            var next = Ui.IconButton("next", "Pagina următoare", () => ShowPage(_page + 1));
            var total = (_entries.Count + PageSize - 1) / PageSize;
            previous.IsEnabled = page > 0;
            next.IsEnabled = page + 1 < total;
            _rows.Children.Add(new StackPanel
            {
                Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
                Children = { previous, Ui.Text($"{page + 1} / {total}", 12, Ui.Muted), next }
            });
        }
        foreach (var item in _entries.Skip(page * PageSize).Take(PageSize)) _rows.Children.Add(Row(item));
    }

    private static string Display(string path) => new(path.Select(c =>
        char.IsControl(c) || char.GetUnicodeCategory(c) is UnicodeCategory.Format or UnicodeCategory.LineSeparator
            or UnicodeCategory.ParagraphSeparator ? '�' : c).ToArray());

    private Border Row(DocumentEntry item)
    {
        var path = item.OutputPath ?? item.InputPath;
        var name = Ui.Text("", 14, bold: true);
        name.Text = Display(Path.GetFileName(path));
        name.ToolTip = Display(path);
        name.TextWrapping = TextWrapping.Wrap;
        name.TextTrimming = TextTrimming.None;
        AutomationProperties.SetAutomationId(name, "SavedDocumentName");
        var location = Ui.Text("", 12, Ui.Muted);
        location.Text = TextCatalog.T("Locație: ", "Location: ", "Расположение: ") + Display(path);
        location.Margin = new Thickness(0, 4, 0, 0);
        AutomationProperties.SetAutomationId(location, "SavedDocumentPath");
        AutomationProperties.SetName(location, location.Text);
        var caption = Ui.Text($"{Ui.Translate(item.Outcome)}  ·  {item.Timestamp.ToLocalTime():g}", 12, Ui.Muted);
        caption.Margin = new Thickness(8, 0, 0, 0);
        var details = new WrapPanel
        {
            Margin = new Thickness(0, 5, 0, 0), Children = { Ui.Chip(item.Format), caption }
        };
        var icon = Ui.Icon(item.OutputPath == null ? "verify" : "document", 18, Ui.Brand);
        icon.Margin = new Thickness(0, 0, 12, 0);
        var summary = new DockPanel { Children = { icon, new StackPanel { Children = { name, location, details } } } };
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        void ActionButton(string symbol, string label, Action action)
        {
            var button = Ui.IconButton(symbol, label, action);
            AutomationProperties.SetName(button, Ui.Translate(label) + " · " + Display(path));
            actions.Children.Add(button);
        }
        if (Path.GetExtension(path).ToLowerInvariant() is ".pdf" or ".xml")
        {
            ActionButton("open", "Deschide", () => Launch(path, false));
            ActionButton("folder", "Arată în Explorer", () => Launch(path, true));
            ActionButton("verify", "Verifică", () => { if (DocumentFileActions.Available(path, Notify)) _verify(path); });
        }
        if (_protect != null)
            ActionButton("lock", TextCatalog.Get("protect_title"), () => _protect(path));
        if (_saved.IsChecked == true)
        {
            if (item.CanDelete)
                ActionButton("trash", "Șterge documentul", () => Delete(item));
            ActionButton("close", RemoveLabel, () => Forget(item));
        }
        var card = Ui.Card(Ui.Row(summary, actions));
        card.Margin = new Thickness(0, 10, 0, 0);
        return card;
    }

    private void Launch(string path, bool reveal) => DocumentFileActions.Open(path, reveal, Notify);

    private void Notify(string message)
    {
        _notice.Text = Ui.Translate(message);
        _notice.Visibility = Visibility.Visible;
        _notice.BringIntoView();
    }

    private bool Confirm(string title, string message, string? path = null) =>
        MessageBox.Show(Window.GetWindow(this),
            (path == null ? "" : Display(path) + "\n\n") + Ui.Translate(message), Ui.Translate(title),
            MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) == MessageBoxResult.Yes;

    private void ClearHistory()
    {
        if (_history.IsChecked != true || !Confirm("Golești lista activității?",
            "Intrările dispar din listă. Documentele semnate rămân pe disc.")) return;
        if (_store.RemoveHistory()) Refresh();
        else Notify(TextCatalog.T("Istoricul nu a putut fi șters.", "Cannot clear history.", "Не удалось очистить историю."));
    }

    private void Delete(DocumentEntry item)
    {
        if (!Confirm("Șterge documentul",
            "Fișierele salvate selectate vor fi șterse din stocare. Acțiunea nu poate fi anulată. Alte copii sunt păstrate.",
            item.OutputPath)) return;
        if (_store.DeleteOutput(item.Id)) Refresh();
        else Notify("Unele documente nu au putut fi șterse și rămân în listă. Verifică accesul la fișiere și încearcă din nou.");
    }

    private void Forget(DocumentEntry item)
    {
        if (!Confirm(RemoveLabel, TextCatalog.T("Fișierul rămâne pe disc.", "The file stays on disk.", "Файл останется на диске."), item.OutputPath)) return;
        if (_store.ForgetOutput(item.Id)) Refresh();
        else Notify("Lista de documente nu a putut fi salvată. Istoricul a fost păstrat. Încearcă din nou.");
    }
}
