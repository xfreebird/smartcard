using System.Text;

namespace MoldSign.Core.Tests;

public sealed class ActivationTests
{
    [Theory]
    [InlineData("--sign", ActivationAction.Sign)]
    [InlineData("--verify", ActivationAction.Verify)]
    [InlineData("--documents", ActivationAction.Documents)]
    [InlineData("--settings", ActivationAction.Settings)]
    [InlineData("--browser", ActivationAction.Browser)]
    [InlineData("--card", ActivationAction.Card)]
    [InlineData("--show", ActivationAction.Show)]
    public void Navigation_actions_round_trip_without_files(string command, ActivationAction expected)
    {
        var request = Assert.IsType<ActivationRequest>(ActivationRequest.Parse([command]));
        var bytes = request.Encode();
        var received = Assert.IsType<ActivationRequest>(ActivationRequest.Decode(bytes, bytes.Length));
        Assert.Equal(expected, received.Action);
        Assert.Empty(received.Files);
    }

    [Fact]
    public void Launch_defaults_to_show_and_only_an_initial_launch_can_set_the_login_mode()
    {
        Assert.Equal(ActivationAction.Show, ActivationRequest.Parse([])!.Action);
        var login = Assert.IsType<ActivationRequest>(ActivationRequest.Parse(["--autostart"]));
        Assert.Equal(ActivationAction.Autostart, login.Action);
        var bytes = login.Encode();
        Assert.Null(ActivationRequest.Decode(bytes, bytes.Length));
    }

    [Fact]
    public void Explorer_files_preserve_order_and_literal_names_without_interpreting_shell_syntax()
    {
        const string first = @"C:\Acte\Școală & Raport (2).PDF";
        const string last = @"D:\Документы\%test% !^$.xml";
        var args = new[] { "--verify", first, last };
        var request = Assert.IsType<ActivationRequest>(ActivationRequest.Parse(args));
        args[1] = @"C:\different.pdf";
        var bytes = request.Encode();
        var received = Assert.IsType<ActivationRequest>(ActivationRequest.Decode(bytes, bytes.Length));
        Assert.Equal(ActivationAction.Verify, received.Action);
        Assert.Equal(new[] { first, last }, received.Files);
        Assert.NotNull(ActivationRequest.Parse(["--sign", @"C:\sample.bin"]));
        Assert.Null(ActivationRequest.Parse(["--verify", @"C:\sample.bin"]));
    }

    [Theory]
    [InlineData("--monitor")]
    [InlineData("--monitor-start")]
    [InlineData("--open-document")]
    [InlineData("--pdf-preview-worker")]
    [InlineData("--pin")]
    [InlineData("--submit")]
    [InlineData("https://example.invalid/")]
    [InlineData(@"C:\sample.pdf")]
    public void The_desktop_pipe_has_no_worker_shell_PIN_or_submission_commands(string command)
    {
        Assert.Null(ActivationRequest.Parse([command]));
        var bytes = Encoding.Unicode.GetBytes(command);
        Assert.Null(ActivationRequest.Decode(bytes, bytes.Length));
    }

    [Theory]
    [InlineData("--settings")]
    [InlineData(@"C:sample.pdf")]
    [InlineData(@"\\server\share\sample.pdf")]
    [InlineData(@"\\?\C:\sample.pdf")]
    [InlineData(@"\\.\pipe\name")]
    [InlineData("file:///C:/sample.pdf")]
    [InlineData("https://example.invalid/sample.pdf")]
    [InlineData(@"C:\file:stream.pdf")]
    [InlineData(@"C:\..\sample.pdf")]
    [InlineData(@"C:\.\sample.pdf")]
    [InlineData(@"C:\folder\\sample.pdf")]
    [InlineData(@"C:\folder.\sample.pdf")]
    [InlineData(@"C:\nul.txt")]
    [InlineData(@"C:\COM1.pdf")]
    [InlineData(@"C:\lpt² .pdf")]
    [InlineData(@"C:\aux\document.pdf")]
    [InlineData("C:\\folder\\file.pdf\" --settings")]
    [InlineData("C:\\folder\\file.pdf\0.txt")]
    [InlineData("C:\\folder\\file.pdf\n--settings")]
    [InlineData("C:\\invoice\u202efdp.exe")]
    [InlineData(@"C:\a*b")]
    [InlineData(@"C:\a?b")]
    [InlineData(@"C:\")]
    public void A_bad_file_rejects_the_whole_activation(string file)
    {
        Assert.Null(ActivationRequest.Parse(["--sign", @"C:\good.pdf", file]));
        var wire = Encoding.Unicode.GetBytes("--sign\nC:\\good.pdf\n" + file);
        Assert.Null(ActivationRequest.Decode(wire, wire.Length));
    }

    [Fact]
    public void Only_sign_and_verify_accept_files_and_the_message_size_is_bounded()
    {
        var path = @"C:\" + new string('x', 256);
        foreach (var command in new[] { "--show", "--documents", "--settings", "--browser", "--card", "--autostart" })
            Assert.Null(ActivationRequest.Parse([command, path]));
        Assert.Null(ActivationRequest.Parse(["--sign", path + "x"]));
        Assert.Null(ActivationRequest.Parse(["--sign", "C:\\\uD800"]));
        var maximum = new[] { "--sign" }.Concat(Enumerable.Repeat(path, ActivationRequest.MaxFiles)).ToArray();
        var bytes = Assert.IsType<ActivationRequest>(ActivationRequest.Parse(maximum)).Encode();
        Assert.InRange(bytes.Length, 1, ActivationRequest.MaxMessageBytes);
        Assert.Equal(ActivationRequest.MaxFiles, ActivationRequest.Decode(bytes, bytes.Length)!.Files.Count);
        Assert.Null(ActivationRequest.Parse([.. maximum, path]));
        Assert.Null(ActivationRequest.Decode(bytes, bytes.Length - 1));
        Assert.Null(ActivationRequest.Decode(bytes, bytes.Length + 2));
        Assert.Null(ActivationRequest.Decode([], 0));
        Assert.Null(ActivationRequest.Decode([0, 0xd8], 2));
        var oversized = new byte[ActivationRequest.MaxMessageBytes + 2];
        Assert.Null(ActivationRequest.Decode(oversized, oversized.Length));
    }
}
