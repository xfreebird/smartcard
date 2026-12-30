using System.Collections;
using System.Text;
using System.Web.Script.Serialization;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using Fields = System.Collections.Generic.Dictionary<string, object>;

namespace MoldSign.Legacy.FrameworkSmoke;

// Runs the CLR 4 build with shared golden vectors and synthetic fixtures only.
internal static partial class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (PdfRenderer.TryRunWorker(Environment.GetCommandLineArgs())) return Environment.ExitCode;
        if (args.Length == 1 && args[0] == "--preview") return CheckPreview();
        if (args.Length == 1 && args[0] == "--browser") return CheckBrowser();
        if (args.Length == 1 && args[0] == "--app-ui") return CheckAppUi();
        if (args.Length == 1 && args[0] == "--app-ui-documents") return CheckAppUiDocuments();
        if (args.Length == 1 && args[0] == "--app-ui-services") return CheckAppUiServices();
        if (args.Length == 1 && args[0] == "--app-ui-security") return CheckAppUiSecurity();
        if (args.Length == 1 && args[0] == "--app-ui-token-settings") return CheckAppUiTokenSettings();
        if (args.Length == 1 && args[0] == "--app-ui-token-pins") return CheckAppUiTokenPins();
        if (args.Length == 1 && args[0] == "--app-ui-token-menu") return CheckAppUiTokenMenu();
        if (args.Length == 1 && args[0] == "--app-ui-token-change") return CheckAppUiTokenChange();
        if (args.Length == 1 && args[0] == "--app-ui-shell") return CheckAppUiShell();
        if (args.Length == 1 && args[0] == "--app-ui-gallery") return CheckAppUiGallery();
        if (args.Length == 1 && args[0] == "--app-ui-validation") return CheckAppUiValidation();
        if (args.Length == 1 && args[0] == "--app-ui-foundations") return CheckAppUiFoundations();
        if (args.Length == 1 && args[0] == "--bluetooth-no-vendor") return CheckBluetoothWithoutVendor();
        var desktop = args is ["--desktop"];
        if (!desktop && args.Length != 0 && !(args.Length == 2 && args[0] == "--out" &&
            args[1].EndsWith(".pdf", StringComparison.OrdinalIgnoreCase)))
        {
            Console.Error.WriteLine("Usage: MoldSign.Legacy.FrameworkSmoke [--out new-file.pdf | --desktop | --preview | --browser | --app-ui | --app-ui-documents | --app-ui-services | --app-ui-security | --app-ui-shell | --app-ui-validation | --app-ui-foundations | --bluetooth-no-vendor]");
            return 2;
        }
        var stage = "eID";
        try
        {
            CheckEid(Load("card-crypto.json"));
            stage = "ePass2003";
            CheckEPass(Load("epass2003.json"));
            CheckEPass(Load("epass2003-tdea.json"), EPass2003Cipher.Tdea);
            stage = "IDPrime";
            CheckIDPrime(Load("idprime.json"));
            stage = "File protection";
            CheckProtection();
            stage = "PIN storage";
            CheckPinStorage();
            stage = "Phone signer";
            CheckPhone();
            stage = "Broadcom ABI";
            CheckBroadcomAbi();
            stage = "MCP";
            CheckMcp();
            stage = "PDF";
            var signed = CheckPdf(desktop);
            CheckOfflineVerification(signed);
            if (args.Length == 2)
            {
                stage = "Synthetic file export";
                using var stream = new FileStream(args[1], FileMode.CreateNew, FileAccess.Write, FileShare.None);
                stream.Write(signed, 0, signed.Length);
            }
            Console.WriteLine("Framework smoke checks passed.");
            return 0;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine($"{stage} failed ({error.GetType().Name}).");
            return 1;
        }
    }

    private static Fields Load(string name)
    {
        using var stream = typeof(Program).Assembly.GetManifestResourceStream(name);
        using var reader = new StreamReader(stream);
        return new JavaScriptSerializer().Deserialize<Fields>(reader.ReadToEnd());
    }

    private static byte[] Bytes(Fields fields, string key) => Hex.Decode((string)fields[key]);
    private static byte[] Ascii(Fields fields, string key) => Encoding.ASCII.GetBytes((string)fields[key]);

    private static void Require(bool condition, string label)
    {
        if (condition) return;
        Console.Error.WriteLine($"Failed {label} check.");
        throw new InvalidOperationException();
    }

    private static void Match(Fields fields, string key, ReadOnlySpan<byte> actual) =>
        Require(actual.SequenceEqual(Bytes(fields, key)), key);

    private static void CheckEid(Fields vector)
    {
        var kdf = (Fields)vector["kdf"];
        var (enc, mac) = IasEcc.DeriveAdminKeys(Ascii(kdf, "seed_ascii"), Ascii(kdf, "serial_ascii"));
        Match(kdf, "kenc", enc);
        Match(kdf, "kmac", mac);
        var auth = (Fields)vector["external_auth"];
        var payload = IasEcc.BuildExternalAuthenticateData(enc, mac, Bytes(auth, "rnd_icc"), Ascii(auth, "sn_icc_ascii"));
        Match(auth, "ciphertext", payload.AsSpan(0, 80));
        Match(auth, "cmac", payload.AsSpan(80));
        var reply = (Fields)vector["response_decode"];
        var plain = IasEcc.OpenExternalAuthenticateResponse(enc, mac, Bytes(reply, "response"));
        Match(reply, "challenge", plain.AsSpan(0, 16));

        var keys = (Fields)vector["session_keys"];
        var (sessEnc, sessMac) = IasEcc.DeriveSessionKeys(Bytes(keys, "k_icc"));
        var sm = (Fields)vector["sm"];
        Match(sm, "sess_enc", sessEnc);
        Match(sm, "sess_mac", sessMac);
        var ssc = Bytes(sm, "ssc_initial");
        Match(sm, "iv_for_ssc_initial", AesPrimitives.EncryptEcb(sessEnc, ssc));
        SecureChannel Channel() => new(sessEnc, sessMac, ssc);
        foreach (Fields wrap in (IEnumerable)sm["wrap"])
            Match(wrap, "wrapped", Channel().Wrap(Bytes(wrap, "apdu")));

        var unwrap = (Fields)sm["unwrap"];
        ApduResponse ReadReply(byte[] response)
        {
            var channel = Channel();
            channel.Wrap(Bytes(unwrap, "command_before"));
            return channel.Unwrap(response);
        }
        var data = Bytes(unwrap, "response");
        var apdu = ReadReply(data);
        Match(unwrap, "data", apdu.Data);
        Match(unwrap, "sw", apdu.Sw);
        data[5] ^= 0x80;
        try { ReadReply(data); throw new InvalidOperationException(); }
        catch (CardException e) when (e.Kind == CardErrorKind.SmOutOfSync) { }

        var cmac = (Fields)vector["cmac"];
        foreach (Fields item in (IEnumerable)cmac["cases"])
            Match(item, "tag", Cmac.Compute(Bytes(cmac, "key"), Bytes(item, "message")));
        foreach (Fields item in (IEnumerable)vector["iso9797"])
        {
            Match(item, "padded", Iso9797.Pad(Bytes(item, "input")));
            Match(item, "input", Iso9797.Unpad(Bytes(item, "padded")));
        }
        var digest = (Fields)vector["digest_info"];
        Match(digest, "digest_info", DigestInfo.Sha256(Ascii(digest, "message_ascii")));
    }

    private static void CheckEPass(Fields vector, EPass2003Cipher cipher = EPass2003Cipher.Aes128)
    {
        var (auth, key) = EPass2003Channel.Handshake(Bytes(vector, "host"), Bytes(vector, "initializeResponse"), cipher);
        Match(vector, "authenticate", auth);
        var counter = new byte[EPass2003Crypto.BlockSize(cipher)];
        Array.Copy(auth, auth.Length - 8, counter, 0, 8);
        byte[] Exchange(string name, string header, byte[] input, ushort? le)
        {
            var pair = (Fields)vector[name];
            counter[counter.Length - 1]++;
            Match(pair, "command", EPass2003Channel.Wrap(Hex.Decode(header), input, le, key, counter, cipher));
            return EPass2003Channel.Unwrap(Bytes(pair, "reply"), key, counter, cipher);
        }
        Exchange("select", "0CA40000", [0x20, 3], 0);
        var challenge = Exchange("challenge", "0C840000", [], 8);
        var answer = EPass2003Crypto.Answer(challenge, (string)vector["syntheticPIN"]);
        Require(Exchange("external", "0C820181", answer, null).Length == 0, "external");
        Require(Exchange("mse", "0C2241B8", Hex.Decode("8001848102A020"), null).Length == 0, "mse");
        var result = Exchange("pso", "0C2A8086", EPass2003Card.SignatureBlock(Bytes(vector, "digestInfo")), 0);
        Require(result.SequenceEqual(Enumerable.Range(0, 256).Select(i => (byte)i)), "pso");
    }

    private static void CheckIDPrime(Fields vector)
    {
        var files = (Fields)vector["files"];
        byte[] Read(ushort id) => Bytes(files, id.ToString("X4"));
        var profile = TokenRecognizer.IDPrimeProfileFor(Bytes(vector, "atr"));
        Require(profile == IDPrimeProfile.Md940, "profile");
        var selected = IDPrimeIdentity.Read(profile!.Value, Read(0x0204), Read(5), Read(0x0101), Read).Single();
        Require(selected.Slot == 2 && selected.PinReference == 0x83, "PIN role");
        Match(vector, "certificate", selected.Der);
        var damaged = Read(selected.File);
        damaged[damaged.Length - 1] ^= 1;
        try { IDPrimeIdentity.CertificateBytes(damaged); throw new InvalidOperationException(); }
        catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedResponse) { }
        var info = Bytes(vector, "digestInfo");
        Match(vector, "select", IDPrimeCard.SelectApplication);
        Match(vector, "mse", IDPrimeCard.SetSigningKey(selected.KeyReference));
        Match(vector, "hash", IDPrimeCard.SetDigest(info.AsSpan(info.Length - 32)));
        Match(vector, "compute", IDPrimeCard.ComputeSignature);
        var signature = Bytes(vector, "signature");
        Require(PhoneSignerDigestPolicy.Verify(signature, info, selected.Der), "RSA signature");
        signature[0] ^= 1;
        Require(!PhoneSignerDigestPolicy.Verify(signature, info, selected.Der), "modified signature");
    }
}
