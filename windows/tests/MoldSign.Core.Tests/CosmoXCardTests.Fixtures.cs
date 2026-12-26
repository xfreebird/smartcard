using static MoldSign.Core.Tests.VectorFile;

namespace MoldSign.Core.Tests;

public partial class CosmoXCardTests
{
    /// <summary>The reference mutual-authentication exchange (10 APDUs) from spec/vectors.</summary>
    internal static (string Apdu, string Response)[] AuthenticationScript()
    {
        var serial = Ascii("kdf", "serial_ascii");
        var seed = Ascii("kdf", "seed_ascii");
        var expectedEa = Hex.Encode([.. Bytes("external_auth", "ciphertext"), .. Bytes("external_auth", "cmac")]);
        return
        [
            ("00A4040010A000000077030C60000000FE0000050000", "9000"),          // SELECT IAS AID
            ("00A4000C023F0000", "9000"),                                      // SELECT MF
            ("00A4020402D00300", "9000"),                                      // SELECT EF D003
            ("00B0000012", "0410" + Hex.Encode(serial) + "9000"),              // exact 18-byte serial framing
            ("00A4020402D00400", "9000"),                                      // SELECT EF D004
            ("00B0000010", Hex.Encode(seed) + "9000"),                         // seed
            ("0022C1A4098004FF40108C830104", "9000"),                          // MSE SET (SM)
            ("0084000010", String("external_auth", "rnd_icc") + "9000"),       // GET CHALLENGE
            ("0082000060" + expectedEa, "6160"),                               // EXTERNAL AUTHENTICATE → 61 60
            ("00C0000060", String("response_decode", "response") + "9000"),   // GET RESPONSE (96 bytes)
        ];
    }

    /// <summary>
    /// The session the card side holds after <see cref="AuthenticationScript"/>: K_ICC from the vector response
    /// (opened with the vector admin keys) → session keys, SSC = plain[8..&lt;16] || rnd_ifd[8..&lt;16].
    /// Feeds <see cref="SimulatedSmCard"/> when a test runs the full Authenticate() first.
    /// </summary>
    internal static (byte[] SessEnc, byte[] SessMac, byte[] Ssc) SessionAfterAuthentication()
    {
        var (kenc, kmac) = IasEcc.DeriveAdminKeys(Ascii("kdf", "seed_ascii"), Ascii("kdf", "serial_ascii"));
        var plain = IasEcc.OpenExternalAuthenticateResponse(kenc, kmac, Bytes("response_decode", "response"));
        var (sessEnc, sessMac) = IasEcc.DeriveSessionKeys(plain.AsSpan(48, 32));
        return (sessEnc, sessMac, IasEcc.InitialSsc(plain));
    }

    // MARK: - Fakes

    // MARK: - Fakes

    /// <summary>Expects an exact APDU sequence ("*" = any) and replays canned responses.</summary>
    internal sealed class ScriptedTransport(params (string Apdu, string Response)[] script) : ICardTransport
    {
        private int _next;

        public string ReaderName => "Fake Reader 0";

        public byte[] Transmit(byte[] apdu)
        {
            Assert.True(_next < script.Length, $"unexpected extra APDU {Hex.Encode(apdu)}");
            var (expected, response) = script[_next++];
            if (expected != "*") Assert.Equal(expected, Hex.Encode(apdu));
            return Hex.Decode(response);
        }

        public void AssertDone() => Assert.Equal(script.Length, _next);

        public void Dispose() { }
    }

    /// <summary>
    /// Card side of IAS/ECC SM for one session: checks each command's MAC, decrypts its data, and answers
    /// with authenticated 99/8E status and optional encrypted 87 data, splitting long replies into 61xx + GET RESPONSE.
    /// </summary>
    internal sealed class SimulatedSmCard(byte[] sessEnc, byte[] sessMac, byte[] ssc) : ICardTransport
    {
        private readonly byte[] _ssc = (byte[])ssc.Clone();
        private byte[] _pending = [];

        public byte[] EfContent { get; init; } = [];
        public Func<byte[], byte[]>? InternalAuthenticate { get; set; }
        public Func<byte[],byte[]>? Decipher { get; set; }
        public Dictionary<int,byte[]> ExtraFiles { get; } = new();
        public ushort VerifyStatus { get; set; } = 0x9000;
        public bool MirrorEofStatus { get; set; }

        /// <summary>
        /// PIN objects by reference (main 03, signature 0A, encryption 0B, unblocking code 04). When set, VERIFY and
        /// CHANGE REFERENCE DATA are checked against them like the chip does; share one dictionary between several
        /// instances for a card that keeps its PINs across presentations. Without it VERIFY answers <see cref="VerifyStatus"/>.
        /// </summary>
        public Dictionary<int, PinObject>? Pins { get; init; }
        public int VerifyAttempts { get; private set; }
        public int ChangeAttempts { get; private set; }
        /// <summary>What the card executed, in order: "INS P1 P2 body-length", e.g. "24 00 8A 16".</summary>
        public List<string> Executed { get; } = [];
        /// <summary>A fault for one command, chosen by instruction and P2.</summary>
        public Func<byte, byte, Fault?>? FaultFor { get; set; }
        private enum Application { MasterFile, Generic, Signature }
        private Application _application = Application.MasterFile;
        private ushort _pendingOuterStatus = 0x9000;
        private int _selectedFile;
        private bool _verified, _decipherSelected;
        public List<byte[]> Commands { get; } = [];
        public List<(int Offset, int Length)> Reads { get; } = [];
        public int GetResponseCount { get; private set; }

        public string ReaderName => "Simulated CosmoX";
        public bool IsLocalReader => true;

        public byte[] Transmit(byte[] apdu)
        {
            if (apdu[1] == 0xC0) // GET RESPONSE
            {
                GetResponseCount++;
                return NextChunk(apdu[4] == 0 ? 256 : apdu[4]);
            }

            var fault = FaultFor?.Invoke(apdu[1], apdu[3]);
            if (fault is { Kind: FaultKind.LostBefore }) throw new CardException(CardErrorKind.CardNotResponding, "The card left the reader");
            if (fault is { Kind: FaultKind.Bare }) return [(byte)(fault.Status >> 8), (byte)fault.Status];

            Commands.Add(apdu);
            Assert.Equal(0x0C, apdu[0] & 0x0C);
            Assert.Equal(0x00, apdu[^1]); // Le=00 always appended
            Increment(_ssc);
            var (data, le) = OpenCommand(apdu);
            Executed.Add($"{apdu[1]:X2} {apdu[2]:X2} {apdu[3]:X2} {data.Length}");
            if (apdu[1] == 0xA4)
            {
                if (apdu[2] == 0x04)
                    _application = data.AsSpan().SequenceEqual(CosmoXCard.GenericAdf) ? Application.Generic
                        : data.AsSpan().SequenceEqual(CosmoXCardPinExtensions.SignatureAdf) ? Application.Signature
                        : throw new Xunit.Sdk.XunitException($"Unknown application {Hex.Encode(data)}");
                if (apdu[2] == 0x00 && data is [0x3F, 0x00]) _application = Application.MasterFile;
            }
            if (Pins is not null && apdu[1] is 0x20 or 0x24 or 0xCB)
            {
                var reply = PinCommand(apdu, data);
                if (fault is { Kind: FaultKind.LostAfter }) throw new CardException(CardErrorKind.CardNotResponding, "The answer was lost");
                return reply;
            }
            if (fault is { Kind: FaultKind.LostAfter }) throw new CardException(CardErrorKind.CardNotResponding, "The answer was lost");

            if(apdu[1]==0xA4 && apdu[2]==2 && data.Length==2) _selectedFile=data[0]*256+data[1];
            if(apdu[1]==0x22 && apdu[3]==0xb8) {Assert.Equal(new byte[]{0x80,1,0x1a,0x84,1,0x82},data);_decipherSelected=true;}
            if(apdu[1]==0x20) {
                _verified=VerifyStatus==0x9000;
                if(!_verified){Increment(_ssc);return [(byte)(VerifyStatus>>8),(byte)VerifyStatus];}
            }
            if(apdu[1]==0x2a) {Assert.True(_verified && _decipherSelected);Assert.Equal(257,data.Length);Assert.Equal(0x81,data[0]);Assert.Equal(0x80,apdu[2]);Assert.Equal(0x86,apdu[3]);}
            byte[]? answer = apdu[1] switch
            {
                0xB0 => Read((apdu[2] << 8) | apdu[3], le ?? 0),
                0x88 => InternalAuthenticate!(data),
                0x2a => Decipher!(data[1..]),
                _ => null, // SELECT, MSE SET: authenticated status-only response
            };
            Increment(_ssc); // the card counts its response, SW-only or not
            ushort status = 0x9000;
            if (MirrorEofStatus && apdu[1] == 0xb0)
            {
                var file = ExtraFiles.GetValueOrDefault(_selectedFile) ?? EfContent;
                var offset = (apdu[2] << 8) | apdu[3];
                if (offset >= file.Length) status = 0x6b00;
                else if (answer!.Length < (le ?? 256)) status = 0x6282;
            }
            _pendingOuterStatus = MirrorEofStatus ? status : (ushort)0x9000;
            _pending = SealResponse(answer ?? [],status);
            return NextChunk(200);
        }

        public void Dispose() { }

        /// <summary>VERIFY, CHANGE REFERENCE DATA and GET DATA for a PIN object, answered under secure messaging.</summary>
        private byte[] PinCommand(byte[] apdu, byte[] data)
        {
            Increment(_ssc); // the card counts its response
            _pendingOuterStatus = 0x9000;
            ushort status;
            byte[] answer = [];
            // P2: 03 is global; with bit 8 set the card looks in the selected application and then in its parents,
            // so 83 finds the main PIN from anywhere, 8A and 8B only in their own application.
            int? reference = apdu[3] switch
            {
                0x03 or 0x83 => 0x03,
                0x8A when _application == Application.Signature => 0x0A,
                0x8B when _application == Application.Generic => 0x0B,
                _ => null,
            };
            if (apdu[1] == 0x20)
            {
                if (reference is null) status = 0x6A88;
                else
                {
                    VerifyAttempts++;
                    status = Check(reference.Value, data);
                    if (reference == 0x03 && status == 0x9000) _verified = true;
                }
            }
            else if (apdu[1] == 0x24)
            {
                if (apdu[2] != 0 || reference is null) status = 0x6A88;
                else
                {
                    ChangeAttempts++;
                    if (data.Length != 16) status = 0x6700;
                    else
                    {
                        status = Check(reference.Value, data[..8]);
                        if (status == 0x9000) Pins![reference.Value].Value = System.Text.Encoding.ASCII.GetString(data, 8, 8);
                    }
                }
            }
            else
            {
                // GET DATA for a PIN object's control parameters: 4D 08 70 06 BF 81 <reference> 02 A0 80
                var hex = Hex.Encode(data);
                if (apdu[2] != 0x3F || apdu[3] != 0xFF || data.Length != 10 || !hex.StartsWith("4D087006BF81", StringComparison.Ordinal) ||
                    !hex.EndsWith("02A080", StringComparison.Ordinal) || _application != Application.MasterFile ||
                    data[6] is not (0x03 or 0x04) || !Pins!.TryGetValue(data[6], out var pin)) status = 0x6A88;
                else
                {
                    byte[] parameters = [0x80, 0x02, 0x00, 0x08, 0x9A, 0x01, (byte)pin.MaxTries, 0x9B, 0x01, (byte)pin.TriesLeft,
                        .. SecureChannel.BuildTlv(0xA1, Hex.Decode("8C05F1000014009C05F100001400"))];
                    var description = SecureChannel.BuildTlv(0xA0, parameters);
                    answer = SecureChannel.BuildTlv(0x70, [0xBF, 0x81, data[6], (byte)description.Length, .. description]);
                    status = 0x9000;
                }
            }
            _pending = SealResponse(answer, status, odd: apdu[1] == 0xCB);
            return NextChunk(200);
        }

        private ushort Check(int reference, ReadOnlySpan<byte> candidate)
        {
            var pin = Pins![reference];
            if (pin.TriesLeft == 0) return 0x6983;
            if (candidate.SequenceEqual(System.Text.Encoding.ASCII.GetBytes(pin.Value))) { pin.TriesLeft = pin.MaxTries; return 0x9000; }
            pin.TriesLeft--;
            return (ushort)(0x63C0 | pin.TriesLeft);
        }

        private byte[] Read(int offset, int length)
        {
            Reads.Add((offset, length));
            return (ExtraFiles.GetValueOrDefault(_selectedFile) ?? EfContent).Skip(offset).Take(length).ToArray();
        }

        private byte[] NextChunk(int max)
        {
            var n = Math.Min(max, _pending.Length);
            var chunk = _pending[..n];
            _pending = _pending[n..];
            byte[] sw = _pending.Length == 0 ? [(byte)(_pendingOuterStatus >> 8),(byte)_pendingOuterStatus] : [0x61, (byte)Math.Min(_pending.Length, 255)];
            return [.. chunk, .. sw];
        }

        private (byte[] Data, int? Le) OpenCommand(byte[] apdu)
        {
            var extended=apdu[4]==0;
            var body = extended?apdu.AsSpan(7,apdu[5]*256+apdu[6]):apdu.AsSpan(5, apdu[4]);
            var macInput = new List<byte>(_ssc);
            macInput.AddRange(Iso9797.Pad([apdu[0], apdu[1], apdu[2], apdu[3]]));
            byte[] data = [];
            int? le = null;
            byte[] mac = [];
            var pos = 0;
            while (pos < body.Length)
            {
                var tag = body[pos];
                int len = body[pos + 1], hdr = 2;
                if (len == 0x81) { len = body[pos + 2]; hdr = 3; }
                else if(len==0x82){len=body[pos+2]*256+body[pos+3];hdr=4;}
                var content = body.Slice(pos + hdr, len);
                if (tag == 0x8E)
                {
                    mac = content.ToArray();
                }
                else
                {
                    macInput.AddRange(body.Slice(pos, hdr + len).ToArray());
                    if (tag == 0x87)
                        data = Iso9797.Unpad(AesPrimitives.DecryptCbc(sessEnc, AesPrimitives.EncryptEcb(sessEnc, _ssc), content[1..]));
                    if (tag == 0x85) // odd instruction: no padding indicator
                        data = Iso9797.Unpad(AesPrimitives.DecryptCbc(sessEnc, AesPrimitives.EncryptEcb(sessEnc, _ssc), content));
                    if (tag == 0x97) le = content[0] == 0 ? 256 : content[0];
                }
                pos += hdr + len;
            }
            Assert.Equal(Hex.Encode(Cmac.Compute(sessMac, Iso9797.Pad(macInput.ToArray())).AsSpan(0, 8)), Hex.Encode(mac));
            return (data, le);
        }

        private byte[] SealResponse(byte[] plain,ushort status, bool odd = false)
        {
            byte[] do87 = [];
            if (plain.Length > 0)
            {
                var enc = AesPrimitives.EncryptCbc(sessEnc, AesPrimitives.EncryptEcb(sessEnc, _ssc), Iso9797.Pad(plain));
                do87 = odd ? SecureChannel.BuildTlv(0x85, enc) : SecureChannel.BuildTlv(0x87,[1,..enc]);
            }
            byte[] do99 = [0x99, 0x02, (byte)(status >> 8), (byte)status];
            var mac = Cmac.Compute(sessMac, Iso9797.Pad([.. _ssc, .. do87, .. do99])).AsSpan(0, 8);
            return [.. do87, .. do99, 0x8E, 0x08, .. mac];
        }

        private static void Increment(byte[] counter) => SecureChannelVectorTests.Increment(counter);
    }

    /// <summary>One PIN object of the simulated card.</summary>
    internal sealed class PinObject(string value, int maxTries)
    {
        public string Value { get; set; } = value;
        public int MaxTries { get; } = maxTries;
        public int TriesLeft { get; set; } = maxTries;
    }

    internal enum FaultKind
    {
        /// <summary>The reader loses the card before the command reaches it.</summary>
        LostBefore,
        /// <summary>The card executes the command and the answer never arrives.</summary>
        LostAfter,
        /// <summary>The card answers outside secure messaging with a status and executes nothing.</summary>
        Bare,
    }

    internal sealed record Fault(FaultKind Kind, ushort Status = 0);
}
