using System.Globalization;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using MoldSign.Core;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static int CheckAppUiFoundations()
    {
        var checks = new FoundationChecks();
        using var watchdog = new System.Threading.Timer(_ =>
        {
            Console.Error.WriteLine("APP_UI_FOUNDATIONS FAIL TIMEOUT " + checks.Stage);
            Environment.Exit(124);
        }, null, 120_000, Timeout.Infinite);
        try
        {
            checks.Run();
            Console.WriteLine("APP_UI_FOUNDATIONS PASS ZLIB OUTPUT_IDENTITY SYSTEM_LOADER IDENTITY_FIELDS CONTRAST");
            return 0;
        }
        catch (Exception)
        {
            // Fixed stage names only: never print document values, native paths
            // or the text of an exception from a Windows component.
            Console.Error.WriteLine("APP_UI_FOUNDATIONS FAIL " + checks.Stage);
            return 1;
        }
    }

    private sealed class FoundationChecks
    {
        private readonly string _folder = Path.Combine(Path.GetTempPath(), "esemnbun-foundations-" + Guid.NewGuid().ToString("N"));
        private bool _created;
        internal string Stage { get; private set; } = "BOOT";
        private string At(string name) => Path.Combine(_folder, name);

        private static void Expect(bool condition)
        {
            if (!condition) throw new InvalidOperationException();
        }

        internal void Run()
        {
            Expect(Environment.OSVersion.Platform == PlatformID.Win32NT &&
                Thread.CurrentThread.GetApartmentState() == ApartmentState.STA);
            try
            {
                Stage = "ZLIB_GOLDEN";
                Compression();
                Stage = "OUTPUT_IDENTITY";
                OutputIdentity();
                Stage = "SYSTEM_LOADER";
                SystemLoader();
                Stage = "IDENTITY_FIELDS";
                Presentation();
                Stage = "CONTRAST";
                Contrast();
            }
            finally
            {
                // This directory was created by this invocation and contains
                // only its synthetic inputs, outputs and injected history.
                if (_created) Directory.Delete(_folder, recursive: true);
            }
        }

        // WCAG 2.1 AA: 4.5:1 for text, 3:1 for the edge of a field, in both palettes.
        private static void Contrast()
        {
            if (SystemParameters.HighContrast) return; // the person's own colours
            static double Light(Brush brush)
            {
                static double Part(byte value)
                {
                    var v = value / 255.0;
                    return v <= 0.03928 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
                }
                var c = ((SolidColorBrush)brush).Color;
                return 0.2126 * Part(c.R) + 0.7152 * Part(c.G) + 0.0722 * Part(c.B);
            }
            static double Ratio(Brush first, Brush second)
            {
                double a = Light(first), b = Light(second);
                return (Math.Max(a, b) + 0.05) / (Math.Min(a, b) + 0.05);
            }
            var dark = Ui.IsDark;
            try
            {
                foreach (var theme in new[] { false, true })
                {
                    Ui.ApplyTheme(theme);
                    Brush[] text = [Ui.Ink, Ui.Muted, Ui.Brand, Ui.Success, Ui.Warning, Ui.Danger];
                    Brush[] behind = [Ui.Surface, Ui.Canvas, Ui.Pane, Ui.Selected, Ui.Hover, Ui.BrandSoft];
                    Expect(text.All(ink => behind.All(paper => Ratio(ink, paper) >= 4.5)));
                    Expect(behind.All(paper => Ratio(Ui.Muted, paper) >= 7));
                    Expect(new[] { Ui.Success, Ui.Warning, Ui.Danger }.All(ink => Ratio(ink, Ui.MessageBackground(ink)) >= 4.5));
                    Expect(Ratio(Ui.OnBrand, Ui.Brand) >= 4.5);
                    Expect(new[] { Ui.Surface, Ui.Canvas }.All(paper => Ratio(Ui.Outline, paper) >= 3));
                }
            }
            finally { Ui.ApplyTheme(dark); }
        }

        private static MemoryStream Exposed(byte[] data) =>
            new(data, 0, data.Length, writable: false, publiclyVisible: true) { Position = data.Length };

        private static byte[] InflatePayload(byte[] encoded)
        {
            Expect(encoded.Length >= 8 && encoded[0] == 0x78 && (encoded[1] & 0x20) == 0 &&
                ((encoded[0] << 8) | encoded[1]) % 31 == 0);
            using var raw = new MemoryStream(encoded, 2, encoded.Length - 6, writable: false);
            using var inflater = new DeflateStream(raw, CompressionMode.Decompress);
            using var output = new MemoryStream();
            inflater.CopyTo(output);
            return output.ToArray();
        }

        private void Compression()
        {
            // Independent RFC 1950 streams produced by zlib. In particular,
            // RFC 1950's Wikipedia Adler-32 example is 0x11E60398.
            var examples = new[]
            {
                (Name: "EMPTY", Plain: Array.Empty<byte>(), Encoded: Hex.Decode("789c030000000001"), Adler: 1u),
                (Name: "HELLO", Plain: Encoding.ASCII.GetBytes("hello"), Encoded: Hex.Decode("789ccb48cdc9c90700062c0215"), Adler: 0x062c0215u),
                (Name: "WIKIPEDIA", Plain: Encoding.ASCII.GetBytes("Wikipedia"), Encoded: Hex.Decode("789c0bcfccce2c484dc94c040011e60398"), Adler: 0x11e60398u)
            };
            foreach (var example in examples)
            {
                Stage = "ZLIB_" + example.Name + "_INDEPENDENT_INFLATE";
                Expect(InflatePayload(example.Encoded).SequenceEqual(example.Plain));
                using var independent = Exposed(example.Encoded);
                Stage = "ZLIB_" + example.Name + "_INDEPENDENT_TRAILER";
                Expect(StampCompression.ValidTrailer(independent, example.Plain));
                independent.Position--;
                Stage = "ZLIB_" + example.Name + "_CONSUMPTION";
                Expect(!StampCompression.ValidTrailer(independent, example.Plain));

                using var written = new MemoryStream();
                Stage = "ZLIB_" + example.Name + "_WRITE";
                StampCompression.Write(written, example.Plain);
                Stage = "ZLIB_" + example.Name + "_WRITE_STREAM";
                Expect(written.CanWrite && written.Position == written.Length);
                var actual = written.ToArray();
                Console.WriteLine("APP_UI_FOUNDATIONS SYNTHETIC_ZLIB " + example.Name + " encoded_length=" + actual.Length);
                Stage = "ZLIB_" + example.Name + "_ENCODED_GOLDEN";
                Expect(example.Plain.Length != 0 || actual.SequenceEqual(example.Encoded));
                Stage = "ZLIB_" + example.Name + "_ENCODED_INFLATE";
                Expect(InflatePayload(actual).SequenceEqual(example.Plain));
                Stage = "ZLIB_" + example.Name + "_ENCODED_CHECKSUM";
                Expect(Trailer(actual) == example.Adler);
                Stage = "ZLIB_" + example.Name + "_ENCODED_TRAILER";
                Expect(StampCompression.ValidTrailer(written, example.Plain));
                written.WriteByte(0); // Write must leave ownership of the stream with its caller.
                Stage = "ZLIB_" + example.Name + "_LEAVE_OPEN";
                Expect(written.Length == actual.Length + 1);
            }

            Stage = "ZLIB_LONG_WRITE";
            var rows = Enumerable.Range(0, 8192).Select(i => unchecked((byte)(i * 73 + 19))).ToArray();
            using var multipleBlocks = new MemoryStream();
            StampCompression.Write(multipleBlocks, rows);
            var compressed = multipleBlocks.ToArray();
            Console.WriteLine("APP_UI_FOUNDATIONS SYNTHETIC_ZLIB LONG encoded_length=" + compressed.Length);
            Stage = "ZLIB_LONG_ENCODED_INFLATE";
            Expect(InflatePayload(compressed).SequenceEqual(rows) && Trailer(compressed) == 0xcef3f0e2u);
            Stage = "ZLIB_LONG_ENCODED_TRAILER";
            Expect(StampCompression.ValidTrailer(multipleBlocks, rows));
            var changedRows = (byte[])rows.Clone();
            changedRows[4096] ^= 1;
            Stage = "ZLIB_LONG_CHANGED_ROWS";
            Expect(!StampCompression.ValidTrailer(multipleBlocks, changedRows));

            var hello = examples[1].Encoded;
            Stage = "ZLIB_HELLO_TRUNCATED";
            for (var length = 0; length < hello.Length; length++)
            {
                using var truncated = Exposed(hello.Take(length).ToArray());
                bool refused = !StampCompression.ValidTrailer(truncated, examples[1].Plain);
                if (!refused) Console.WriteLine("APP_UI_FOUNDATIONS SYNTHETIC_ZLIB TRUNCATED length=" + length);
                Expect(refused);
            }
            var damaged = (byte[])hello.Clone();
            damaged[damaged.Length - 1] ^= 1;
            using var corruptTrailer = Exposed(damaged);
            Stage = "ZLIB_HELLO_CORRUPT_TRAILER";
            Expect(!StampCompression.ValidTrailer(corruptTrailer, examples[1].Plain));

            // ValidTrailer checks the consumed stream position and the final
            // Adler-32 against already decoded rows. It does not decompress,
            // authenticate, or validate the compressed payload itself.
            damaged = (byte[])hello.Clone();
            damaged[2] ^= 1;
            using var untouchedTrailer = Exposed(damaged);
            Stage = "ZLIB_HELLO_TRAILER_ONLY_CONTRACT";
            Expect(StampCompression.ValidTrailer(untouchedTrailer, examples[1].Plain));
        }

        private static uint Trailer(byte[] data)
        {
            int n = data.Length;
            return ((uint)data[n - 4] << 24) | ((uint)data[n - 3] << 16) |
                   ((uint)data[n - 2] << 8) | data[n - 1];
        }

        private void OutputIdentity()
        {
            Expect(!Directory.Exists(_folder) && !File.Exists(_folder));
            Directory.CreateDirectory(_folder);
            _created = true;
            var historyFolder = At("history");
            // The store envelope is a fixture transform, not current-user
            // DPAPI. The output identity/deletion delegates remain production.
            DocumentHistory History() => new(historyFolder, bytes => (byte[])bytes.Clone(), bytes => (byte[])bytes.Clone());
            var history = History();
            byte[] input = Encoding.ASCII.GetBytes("fictional source document");
            byte[] output = Encoding.ASCII.GetBytes("fictional PDF output; identity checks only");
            File.WriteAllBytes(At("input.bin"), input);
            File.WriteAllBytes(At("result.pdf"), output);
            var original = DocumentOutput.Identity(At("result.pdf"));
            Expect(original != null && original == DocumentOutput.Identity(At("result.pdf")));
            Expect(history.Record(At("input.bin"), At("result.pdf"), "PAdES-T", "Semnat"));
            var recorded = History().SavedOutputs().Single();
            Expect(recorded.CanDelete && recorded.FileIdentity == original && recorded.InputPath.Length == 0);

            // Preserve the original inode and put identical bytes at its old
            // path. Matching names and contents cannot authorize replacement deletion.
            File.Move(At("result.pdf"), At("original-moved.pdf"));
            File.WriteAllBytes(At("result.pdf"), output);
            Expect(DocumentOutput.Identity(At("result.pdf")) != original);
            Expect(!history.DeleteOutput(recorded.Id));
            Expect(File.ReadAllBytes(At("result.pdf")).SequenceEqual(output) &&
                File.ReadAllBytes(At("original-moved.pdf")).SequenceEqual(output));
            Expect(History().SavedOutputs().Single().Id == recorded.Id);
            File.Move(At("result.pdf"), At("replacement.pdf"));
            File.Move(At("original-moved.pdf"), At("result.pdf"));
            Expect(DocumentOutput.Identity(At("result.pdf")) == original);
            Expect(history.DeleteOutput(recorded.Id) && !File.Exists(At("result.pdf")));
            Expect(History().SavedOutputs().Count == 0 && History().Entries().Count == 1);
            Expect(File.ReadAllBytes(At("replacement.pdf")).SequenceEqual(output));

            Stage = "OUTPUT_CHANGED";
            File.WriteAllText(At("changed.xml"), "<fictional/>");
            Expect(history.Record(At("input.bin"), At("changed.xml"), "XAdES-BES", "Semnat"));
            var changed = history.SavedOutputs().Single();
            File.WriteAllText(At("changed.xml"), "<fictional>changed after recording</fictional>");
            Expect(!history.DeleteOutput(changed.Id) && File.ReadAllText(At("changed.xml")).Contains("changed after recording"));
            Expect(history.ForgetOutput(changed.Id) && File.Exists(At("changed.xml")));

            Stage = "OUTPUT_SHARING";
            File.WriteAllBytes(At("locked.pdf"), output);
            Expect(history.Record(At("input.bin"), At("locked.pdf"), "PAdES-T", "Semnat"));
            var locked = history.SavedOutputs().Single();
            using (var held = new FileStream(At("locked.pdf"), FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                Expect(!history.DeleteOutput(locked.Id) && File.Exists(At("locked.pdf")));
                Expect(held.ReadByte() == output[0]);
            }
            Expect(history.DeleteOutput(locked.Id) && !File.Exists(At("locked.pdf")));

            Stage = "OUTPUT_MISSING";
            File.WriteAllText(At("removed.xml"), "<fictional/>");
            Expect(history.Record(At("input.bin"), At("removed.xml"), "XAdES-BES", "Semnat"));
            var removed = history.SavedOutputs().Single();
            File.Delete(At("removed.xml"));
            Expect(!history.DeleteOutput(removed.Id) && history.SavedOutputs().Single().Id == removed.Id);
            Expect(history.ForgetOutput(removed.Id) && history.SavedOutputs().Count == 0);
            Expect(!history.DeleteOutput(removed.Id));

            Stage = "OUTPUT_INELIGIBLE";
            File.WriteAllText(At("unsupported.txt"), "fictional output");
            Directory.CreateDirectory(At("directory.pdf"));
            Expect(DocumentOutput.Identity(At("unsupported.txt")) == null &&
                DocumentOutput.Identity(At("directory.pdf")) == null &&
                DocumentOutput.Identity(At("missing.pdf")) == null &&
                DocumentOutput.Identity(At("replacement.pdf") + ":alternate") == null);
            Expect(!DocumentOutput.Delete(At("unsupported.txt"), original!) &&
                !DocumentOutput.Delete(At("directory.pdf"), original!) &&
                !DocumentOutput.Delete(At("replacement.pdf"), original!));
            Expect(File.ReadAllBytes(At("input.bin")).SequenceEqual(input) &&
                File.ReadAllBytes(At("replacement.pdf")).SequenceEqual(output));
            Expect(history.RemoveHistory() && History().Entries().Count == 0);
        }

        private static void SystemLoader()
        {
            WindowsLibraries.RequireSystemSearch();
            var systemDll = Path.Combine(Environment.SystemDirectory, "kernel32.dll");
            Expect(Path.IsPathRooted(systemDll));
            // Only a fixed trusted OS module is loaded by this test helper.
            // No permitted vendor filename is passed to LoadClient.
            var module = FoundationLoadLibraryExW(systemDll, IntPtr.Zero, 0x800);
            Expect(module != IntPtr.Zero);
            try
            {
                Expect(WindowsLibraries.TryGetExport(module, "GetCurrentProcessId", out var address) && address != IntPtr.Zero);
                Expect(!WindowsLibraries.TryGetExport(module, "eSemnBun_Synthetic_Missing_Export", out var absent) && absent == IntPtr.Zero);
            }
            finally { WindowsLibraries.Free(module); }
            Expect(WindowsLibraries.LoadClient("kernel32.dll") == IntPtr.Zero &&
                WindowsLibraries.LoadClient(systemDll) == IntPtr.Zero &&
                WindowsLibraries.LoadClient(@"..\kernel32.dll") == IntPtr.Zero &&
                WindowsLibraries.LoadClient("eTPKCS11.dll.unapproved") == IntPtr.Zero);
        }

        private static void Presentation()
        {
            var language = TextCatalog.LanguageCode;
            var culture = CultureInfo.CurrentCulture;
            var uiCulture = CultureInfo.CurrentUICulture;
            var defaultCulture = CultureInfo.DefaultThreadCurrentCulture;
            var defaultUiCulture = CultureInfo.DefaultThreadCurrentUICulture;
            var dark = Ui.IsDark;
            try
            {
                Ui.ApplyTheme(false);
                string[] complete = ["TEST0001", "EXAMPLE", "ANNA MARIA", "UTO", "UTO", "F", "740812", "390228",
                    "Oraș Exemplu", "Strada Exemplu 1", "TEST-123", "Semnat", "19740812"];
                foreach (var selectedLanguage in new[] { "en", "ro", "ru" })
                {
                    TextCatalog.Use(selectedLanguage);
                    var fields = FieldValues(Identity(complete));
                    Expect(fields.Count == 10 && fields[TextCatalog.Get("identity_name")] == "Semnat" &&
                        fields[TextCatalog.Get("identity_personal")] == "TEST-123" &&
                        fields[TextCatalog.Get("identity_number")] == "TEST0001" &&
                        fields[TextCatalog.Get("identity_birth")] == "12 08 1974" &&
                        fields[TextCatalog.Get("identity_expiry")] == "28 02 2039" &&
                        fields[TextCatalog.Get("identity_nationality")] == "UTO" &&
                        fields[TextCatalog.Get("identity_state")] == "UTO" &&
                        fields[TextCatalog.Get("identity_sex")] == "F" &&
                        fields[TextCatalog.Get("identity_place")] == "Oraș Exemplu" &&
                        fields[TextCatalog.Get("identity_address")] == "Strada Exemplu 1");
                }

                TextCatalog.Use("en");
                var futureBirthday = DateTime.Today.AddYears(1);
                string[] minimal = ["TEST0002", "EXAMPLE", "", "UTO", "UTO", "<",
                    futureBirthday.ToString("yyMMdd", CultureInfo.InvariantCulture), "390228", "  ", "", "", "", ""];
                var omitted = FieldValues(Identity(minimal));
                Expect(omitted.Count == 6 && omitted[TextCatalog.Get("identity_name")] == "EXAMPLE" &&
                    omitted[TextCatalog.Get("identity_birth")] == futureBirthday.AddYears(-100).ToString("dd MM yyyy", CultureInfo.InvariantCulture) &&
                    !omitted.ContainsKey(TextCatalog.Get("identity_personal")) &&
                    !omitted.ContainsKey(TextCatalog.Get("identity_sex")) &&
                    !omitted.ContainsKey(TextCatalog.Get("identity_place")) &&
                    !omitted.ContainsKey(TextCatalog.Get("identity_address")));
                minimal[2] = "ANNA MARIA";
                minimal[5] = "M";
                var fallback = FieldValues(Identity(minimal));
                Expect(fallback.Count == 7 && fallback[TextCatalog.Get("identity_name")] == "EXAMPLE ANNA MARIA" &&
                    fallback[TextCatalog.Get("identity_sex")] == "M");
            }
            finally
            {
                Ui.ApplyTheme(dark);
                TextCatalog.Use(language);
                CultureInfo.CurrentCulture = culture;
                CultureInfo.CurrentUICulture = uiCulture;
                CultureInfo.DefaultThreadCurrentCulture = defaultCulture;
                CultureInfo.DefaultThreadCurrentUICulture = defaultUiCulture;
            }
        }

        private static Dictionary<string, string> FieldValues(IdentityDocument document)
        {
            // Fields is presentation only. Do not construct a PhoneSigner,
            // call Show, decode a portrait or request any identity information.
            var panel = PhoneIdentityWindow.Fields(document);
            Expect(panel.Children.Count % 2 == 0);
            var result = new Dictionary<string, string>(StringComparer.Ordinal);
            for (int index = 0; index < panel.Children.Count; index += 2)
            {
                var label = panel.Children[index] as TextBlock;
                var value = panel.Children[index + 1] as TextBlock;
                Expect(label != null && value != null && !string.IsNullOrWhiteSpace(label.Text) &&
                    !string.IsNullOrWhiteSpace(value.Text) && label.Text != value.Text);
                result.Add(label!.Text, value!.Text);
            }
            panel.Measure(new Size(500, double.PositiveInfinity));
            panel.Arrange(new Rect(0, 0, 500, panel.DesiredSize.Height));
            panel.UpdateLayout();
            Expect(panel.DesiredSize.Height > 0 && panel.DesiredSize.Width <= 500);
            panel.Children.Clear();
            return result;
        }

        private static IdentityDocument Identity(string[] fields)
        {
            Expect(fields.Length == 13);
            // Four generated grayscale pixels from IdentityTestSupport.cs.
            // No portrait or document belonging to a person is read.
            byte[] portrait = Convert.FromBase64String(
                "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwS" +
                "ExIQEw8QEBD/wAALCAACAAIBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABcQAQADAAAAAAAAAAAAAAAAAAEAETH/2gAIAQEAAD8ALECsJ//Z");
            byte[] certificate = [0x30, 3, 2, 1, 1]; // Fictional binding bytes, not a signing identity.
            using var sha = SHA256.Create();
            using var stream = new MemoryStream();
            using (var writer = new BinaryWriter(stream, Encoding.UTF8, leaveOpen: true))
            {
                writer.Write(new byte[] { 0x49, 0x44, 0x50, 1 });
                writer.Write(sha.ComputeHash(certificate));
                foreach (var field in fields)
                {
                    var encoded = Encoding.UTF8.GetBytes(field);
                    Expect(encoded.Length <= 255);
                    writer.Write((byte)encoded.Length);
                    writer.Write(encoded);
                }
                writer.Write(portrait);
                writer.Flush();
            }
            var body = stream.ToArray();
            stream.Write(sha.ComputeHash(body), 0, 32);
            return IdentityDocument.FromSavedPreview(stream.ToArray(), certificate);
        }

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("kernel32.dll", EntryPoint = "LoadLibraryExW", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern IntPtr FoundationLoadLibraryExW(string path, IntPtr reserved, uint flags);
    }
}
