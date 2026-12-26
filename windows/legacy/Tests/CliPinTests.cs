using System.Text.Json;
using MoldSign.Cli;

namespace MoldSign.Core.Tests;

/// <summary>PIN input and service guards. Every value and response is synthetic.</summary>
public sealed class CliPinTests
{
    private const string ReaderName = "Synthetic eID reader 1";
    private const string Current = "oldPIN!8";
    private const string Replacement = "86427531";

    private sealed class NoInput : TextReader
    {
        public override int Read() => throw new InvalidOperationException("Unexpected standard input access");
    }

    private sealed class Cards : ICardAccess
    {
        internal IReadOnlyList<SmartCardReaderInfo> Readers = [new(ReaderName, true)];
        internal readonly List<bool> Enumerations = [];
        public IReadOnlyList<SmartCardReaderInfo> ListReaders(bool withoutConnecting = false)
        { Enumerations.Add(withoutConnecting); return Readers; }
        public ICardTransport Connect(string? readerName) => throw new InvalidOperationException("Unexpected physical connection");
        public ICardTransport ConnectIdentity(string? readerName) => Connect(readerName);
    }

    private sealed class PinService : ICliPinService
    {
        internal CardPinStatus StatusResult = new(7, 10, 4, 5);
        internal CardPinStatus? ChangeResult = new(10, 10);
        internal Exception? Failure;
        internal int StatusCalls, ChangeCalls;
        internal string? Reader, CurrentPin, NewPin;
        public CardPinStatus Status(string reader)
        {
            StatusCalls++; Reader = reader;
            if (Failure != null) throw Failure;
            return StatusResult;
        }
        public CardPinStatus? Change(string current, string replacement, string reader)
        {
            ChangeCalls++; Reader = reader; CurrentPin = current; NewPin = replacement;
            if (Failure != null) throw Failure;
            return ChangeResult;
        }
    }

    private sealed class Host
    {
        internal readonly StringWriter Out = new(), Error = new();
        internal readonly Cards Cards = new();
        internal readonly PinService Service = new();
        internal readonly Dictionary<string, string> Environment = new(StringComparer.Ordinal);
        internal readonly List<string> EnvironmentReads = [], Prompts = [];
        internal readonly Queue<string?> PromptReplies = new();
        internal int Factories;
        internal CliHost Value(TextReader? input = null, bool redirected = true) => new()
        {
            In = input ?? new NoInput(), Out = Out, Error = Error, Cards = Cards,
            IsInputRedirected = () => redirected,
            GetEnvironmentVariable = name => { EnvironmentReads.Add(name); return Environment.GetValueOrDefault(name); },
            PromptHidden = prompt => { Prompts.Add(prompt); return PromptReplies.Dequeue(); },
            PinServiceFactory = () => { Factories++; return Service; }
        };
        internal void NoCardAccess()
        {
            Assert.Empty(Cards.Enumerations);
            Assert.Equal(0, Factories + Service.StatusCalls + Service.ChangeCalls);
        }
        internal void NoSecretsPrinted()
        {
            Assert.DoesNotContain(Current, Out.ToString() + Error.ToString());
            Assert.DoesNotContain(Replacement, Out.ToString() + Error.ToString());
        }
    }

    [Fact]
    public void Status_reads_counters_once_with_the_exact_reader_without_private_input()
    {
        var host = new Host();
        Assert.Equal(0, CliApp.Run(["pin", "status", "--reader", ReaderName], host.Value()));
        Assert.Equal([true], host.Cards.Enumerations);
        Assert.Equal(ReaderName, host.Service.Reader);
        Assert.Equal(1, host.Service.StatusCalls);
        Assert.Equal(0, host.Service.ChangeCalls);
        Assert.Contains("PIN: 7 of 10 attempts left", host.Out.ToString());
        Assert.Contains("PUK: 4 of 5 attempts left", host.Out.ToString());
        Assert.Empty(host.EnvironmentReads);
        Assert.Empty(host.Prompts);
    }

    [Fact]
    public void Redirected_change_reads_two_lines_before_one_service_request()
    {
        var host = new Host();
        Assert.Equal(0, CliApp.Run(["pin", "change", "--pin-stdin", "--silent"],
            host.Value(new StringReader(Current + "\r\n" + Replacement + "\r\n"))));
        Assert.Equal([true], host.Cards.Enumerations);
        Assert.Equal(Current, host.Service.CurrentPin);
        Assert.Equal(Replacement, host.Service.NewPin);
        Assert.Equal(ReaderName, host.Service.Reader);
        Assert.Equal(1, host.Service.ChangeCalls);
        Assert.Equal(0, host.Service.StatusCalls);
        Assert.Empty(host.EnvironmentReads);
        Assert.Empty(host.Prompts);
        Assert.Contains("PIN changed.", host.Out.ToString());
        host.NoSecretsPrinted();
    }

    [Fact]
    public void Silent_change_accepts_both_explicit_environment_values_without_stdin_or_prompts()
    {
        var host = new Host();
        host.Environment["MSIGN_PIN"] = Current;
        host.Environment["MSIGN_NEW_PIN"] = Replacement;
        Assert.Equal(0, CliApp.Run(["pin", "change", "--silent"], host.Value()));
        Assert.Equal(["MSIGN_PIN", "MSIGN_NEW_PIN"], host.EnvironmentReads);
        Assert.Empty(host.Prompts);
        Assert.Equal(1, host.Service.ChangeCalls);
        host.NoSecretsPrinted();
    }

    [Fact]
    public void Interactive_change_requires_hidden_new_PIN_confirmation()
    {
        var host = new Host();
        foreach (var line in new[] { Current, Replacement, Replacement }) host.PromptReplies.Enqueue(line);
        Assert.Equal(0, CliApp.Run(["pin", "change"], host.Value(redirected: false)));
        Assert.Equal(3, host.Prompts.Count);
        Assert.Equal(1, host.Service.ChangeCalls);
        host.NoSecretsPrinted();
    }

    [Theory]
    [InlineData("different")]
    [InlineData(null)]
    public void Mismatch_or_cancelled_confirmation_stops_before_reader_enumeration(string? confirmation)
    {
        var host = new Host();
        foreach (var line in new[] { Current, Replacement, confirmation }) host.PromptReplies.Enqueue(line);
        Assert.Equal(1, CliApp.Run(["pin", "change"], host.Value(redirected: false)));
        host.NoCardAccess();
        host.NoSecretsPrinted();
    }

    [Theory]
    [InlineData("short", Replacement)]
    [InlineData("ninechars", Replacement)]
    [InlineData("nonascıı", Replacement)]
    [InlineData(Current, "1234567")]
    [InlineData(Current, "123456789")]
    [InlineData(Current, "1234A678")]
    [InlineData(Current, "１２３４５６７８")]
    [InlineData("12345678", "12345678")]
    [InlineData(Current, "")]
    public void Invalid_values_are_refused_before_any_card_access(string current, string replacement)
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["pin", "change", "--pin-stdin"],
            host.Value(new StringReader(current + "\n" + replacement + "\n"))));
        host.NoCardAccess();
        Assert.DoesNotContain(current, host.Error.ToString());
        if (replacement.Length != 0) Assert.DoesNotContain(replacement, host.Error.ToString());
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void PIN_stdin_always_requires_redirection_to_prevent_echo(bool silent)
    {
        var host = new Host();
        var args = new List<string> { "pin", "change", "--pin-stdin" };
        if (silent) args.Add("--silent");
        Assert.Equal(1, CliApp.Run(args, host.Value(redirected: false)));
        host.NoCardAccess();
        Assert.Empty(host.Prompts);
    }

    [Theory]
    [InlineData("MSIGN_PIN")]
    [InlineData("MSIGN_NEW_PIN")]
    public void A_single_environment_value_cannot_trigger_a_silent_or_redirected_prompt(string provided)
    {
        var host = new Host();
        host.Environment[provided] = provided == "MSIGN_PIN" ? Current : Replacement;
        Assert.Equal(1, CliApp.Run(["pin", "change", "--silent"], host.Value()));
        host.NoCardAccess();
        Assert.Empty(host.Prompts);
    }

    [Theory]
    [InlineData("--epass2003")]
    [InlineData("--safenet")]
    [InlineData("--safenet-client")]
    [InlineData("--cryptomate-client")]
    [InlineData("--experimental-tokens")]
    [InlineData("--use-saved-pin")]
    [InlineData("--new-pin=" + Replacement)]
    [InlineData("--current-pin=" + Current)]
    public void Token_saved_PIN_and_secret_argv_options_are_refused_before_input(string option)
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["pin", "change", option], host.Value()));
        host.NoCardAccess();
        Assert.Empty(host.Prompts);
        Assert.Empty(host.EnvironmentReads);
        host.NoSecretsPrinted();
    }

    [Fact]
    public void Status_rejects_PIN_stdin_without_consuming_it()
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["pin", "status", "--pin-stdin"], host.Value()));
        host.NoCardAccess();
        Assert.Empty(host.EnvironmentReads);
    }

    [Fact]
    public void An_explicit_reader_must_match_exactly_without_fallback()
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["pin", "status", "--reader", "Synthetic"], host.Value()));
        Assert.Equal([true], host.Cards.Enumerations);
        Assert.Equal(0, host.Factories);
        Assert.Empty(host.EnvironmentReads);
    }

    [Fact]
    public void A_missing_reader_has_exit_5_without_a_service_or_secret_lookup()
    {
        var host = new Host(); host.Cards.Readers = [];
        Assert.Equal(5, CliApp.Run(["pin", "status"], host.Value()));
        Assert.Equal(0, host.Factories);
        Assert.Empty(host.EnvironmentReads);
    }

    [Theory]
    [InlineData(PinChangeFailure.WrongPin, false, 3)]
    [InlineData(PinChangeFailure.WrongPin, true, 7)]
    [InlineData(PinChangeFailure.Blocked, false, 4)]
    [InlineData(PinChangeFailure.Blocked, true, 7)]
    [InlineData(PinChangeFailure.DifferentPin, true, 7)]
    [InlineData(PinChangeFailure.Refused, false, 7)]
    [InlineData(PinChangeFailure.Stopped, true, 7)]
    [InlineData(PinChangeFailure.OutcomeUnknown, false, 7)]
    [InlineData(PinChangeFailure.OutcomeUnknown, true, 7)]
    public void Failed_changes_are_never_retried_and_do_not_print_raw_errors(PinChangeFailure failure, bool partial, int expected)
    {
        var host = new Host();
        host.Service.Failure = new PinChangeException(failure, "RAW-EXCEPTION-SECRET", CardPinReference.Main,
            partial ? [CardPinReference.Signature, CardPinReference.Encryption] : [], remainingAttempts: 2);
        Assert.Equal(expected, CliApp.Run(["pin", "change", "--pin-stdin"],
            host.Value(new StringReader(Current + "\n" + Replacement + "\n"))));
        Assert.Equal(1, host.Service.ChangeCalls);
        Assert.Equal(0, host.Service.StatusCalls);
        Assert.DoesNotContain("RAW-EXCEPTION-SECRET", host.Error.ToString());
        if (partial) Assert.Contains("Already changed on the card: signature, encryption PIN.", host.Error.ToString());
        if (failure == PinChangeFailure.OutcomeUnknown) Assert.Contains("outcome of the main PIN change is unknown", host.Error.ToString());
        host.NoSecretsPrinted();
    }

    [Fact]
    public void PIN_JSON_is_rejected_before_private_input_and_capabilities_advertise_the_PIN_command()
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["pin", "change", "--json"], host.Value()));
        using (var json = JsonDocument.Parse(host.Out.ToString()))
            Assert.Equal("UNSUPPORTED", json.RootElement.GetProperty("error").GetProperty("code").GetString());
        host.NoCardAccess();
        Assert.Empty(host.EnvironmentReads);
        var discovery = new Host();
        Assert.Equal(0, CliApp.Run(["capabilities", "--json"], discovery.Value()));
        using var capabilities = JsonDocument.Parse(discovery.Out.ToString());
        Assert.Contains("pin", capabilities.RootElement.GetProperty("data").GetProperty("commands")
            .EnumerateArray().Select(command => command.GetString()));
        discovery.NoCardAccess();
    }

    [Fact]
    public void Diagnostic_events_do_not_contain_PIN_values_reader_names_or_raw_failures()
    {
        using var files = new SigningCoreTests.TestFiles();
        var log = Path.Combine(files.DirectoryPath, "pin-command.jsonl");
        var host = new Host();
        host.Service.Failure = new PinChangeException(PinChangeFailure.OutcomeUnknown, "RAW-EXCEPTION-SECRET",
            CardPinReference.Encryption, [CardPinReference.Signature]);
        Assert.Equal(7, CliApp.Run(["pin", "change", "--pin-stdin", "--diagnostic-log", log],
            host.Value(new StringReader(Current + "\n" + Replacement + "\n"))));
        var contents = File.ReadAllText(log);
        Assert.DoesNotContain(Current, contents);
        Assert.DoesNotContain(Replacement, contents);
        Assert.DoesNotContain(ReaderName, contents);
        Assert.DoesNotContain("RAW-EXCEPTION-SECRET", contents);
        var events = File.ReadAllLines(log).Select(line =>
        {
            using var parsed = JsonDocument.Parse(line);
            return parsed.RootElement.GetProperty("e").GetString();
        });
        Assert.Equal(["log.start", "cli.command", "cli.exit"], events);
    }
}
