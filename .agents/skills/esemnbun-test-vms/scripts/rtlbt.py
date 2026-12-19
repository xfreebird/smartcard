"""Talks HCI to a Realtek RTL8761B USB Bluetooth adapter from the Mac: info, an LE listening test, firmware load.
The firmware is the public rtl_bt/rtl8761bu_fw.bin of linux-firmware; the steps follow Linux's btrtl driver."""
import struct, sys, time
import usb.core, usb.util, usb.backend.libusb1

VID, PID = 0x2357, 0x0604
backend = usb.backend.libusb1.get_backend(find_library=lambda _: "/opt/homebrew/lib/libusb-1.0.dylib")

class Adapter:
    def __init__(self):
        self.dev = None
        for _ in range(25):                       # it is away for a moment after a re-enumeration
            self.dev = usb.core.find(idVendor=VID, idProduct=PID, backend=backend)
            if self.dev is not None: break
            time.sleep(0.2)
        if self.dev is None: sys.exit("adapter not found")
        try:
            self.dev.get_active_configuration()
        except usb.core.USBError:
            self.dev.set_configuration(1)
        usb.util.claim_interface(self.dev, 0)
        self.buffer = bytearray()
        self.drain()

    def drain(self):
        try:
            while True: self.dev.read(0x81, 16, 30)
        except usb.core.USBError:
            pass
        self.buffer.clear()

    def event(self, timeout):
        """One whole HCI event (code, parameters) or None when nothing arrives in time."""
        deadline = time.monotonic() + timeout
        while True:
            if len(self.buffer) >= 2 and len(self.buffer) >= 2 + self.buffer[1]:
                n = 2 + self.buffer[1]
                packet, self.buffer = bytes(self.buffer[:n]), self.buffer[n:]
                return packet[0], packet[2:]
            left = deadline - time.monotonic()
            if left <= 0: return None
            try:
                self.buffer += bytes(self.dev.read(0x81, 16, int(max(20, min(left, 0.5) * 1000))))
            except usb.core.USBTimeoutError:
                pass

    def command(self, opcode, params=b"", timeout=3.0):
        """Sends one command and returns the return parameters of its Command Complete (status first)."""
        self.dev.ctrl_transfer(0x20, 0, 0, 0, struct.pack("<HB", opcode, len(params)) + params)
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            e = self.event(deadline - time.monotonic())
            if e is None: break
            code, p = e
            if code == 0x0E and struct.unpack_from("<H", p, 1)[0] == opcode: return p[3:]
            if code == 0x0F and struct.unpack_from("<H", p, 2)[0] == opcode: return bytes([p[0]])
        raise TimeoutError(f"no answer to {opcode:#06x}")

    def version(self):
        r = self.command(0x1001)
        status, hci_ver, hci_rev, lmp_ver, manufacturer, lmp_subver = struct.unpack("<BBHBHH", r[:9])
        return dict(status=status, hci_ver=hci_ver, hci_rev=hci_rev, lmp_ver=lmp_ver, manufacturer=manufacturer, lmp_subver=lmp_subver)

def info(a):
    a.command(0x0C03)
    v = a.version()
    print("version: hci %(hci_ver)#x rev %(hci_rev)#06x, lmp %(lmp_ver)#x subver %(lmp_subver)#06x, manufacturer %(manufacturer)#06x" % v)
    return v

def scan(a, seconds=6):
    a.command(0x0C03)
    a.command(0x0C01, bytes.fromhex("ffffffffff1f0020"))          # event mask with LE Meta
    a.command(0x2001, bytes.fromhex("1f00000000000000"))          # LE event mask
    a.command(0x200B, struct.pack("<BHHBB", 1, 0x0010, 0x0010, 0, 0))
    status = a.command(0x200C, bytes([1, 0]))[0]
    seen, reports = set(), 0
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        e = a.event(end - time.monotonic())
        if e and e[0] == 0x3E and e[1][0] == 0x02:
            reports += 1
            seen.add(bytes(e[1][4:10]))
    a.command(0x200C, bytes([0, 0]))
    print(f"LE scan enable status {status}; advertising reports in {seconds}s: {reports} from {len(seen)} devices")
    return reports

def load(a, fw_path, cfg_path):
    a.command(0x0C03)
    v = a.version()
    if v["lmp_subver"] != 0x8761:
        print("not in ROM state (subver %#06x): firmware is already loaded" % v["lmp_subver"]); return
    rom = a.command(0xFC6D)
    if rom[0] != 0: sys.exit(f"ROM version refused: {rom.hex()}")
    rom_version = rom[1]
    fw = open(fw_path, "rb").read()
    if fw[:8] != b"Realtech": sys.exit("unexpected firmware format")
    fw_version, count = struct.unpack_from("<IH", fw, 8)
    chip_ids = struct.unpack_from(f"<{count}H", fw, 14)
    lengths = struct.unpack_from(f"<{count}H", fw, 14 + 2 * count)
    offsets = struct.unpack_from(f"<{count}I", fw, 14 + 4 * count)
    if rom_version + 1 not in chip_ids: sys.exit(f"no patch for ROM version {rom_version}")
    i = chip_ids.index(rom_version + 1)
    patch = bytearray(fw[offsets[i]:offsets[i] + lengths[i]])
    patch[-4:] = struct.pack("<I", fw_version)
    data = bytes(patch) + open(cfg_path, "rb").read()
    fragments = len(data) // 252 + 1
    j = 0
    for n in range(fragments):
        index = j; j += 1
        if index == 0x7F: j = 1
        piece = data[n * 252:(n + 1) * 252]
        if n == fragments - 1: index |= 0x80
        r = a.command(0xFC20, bytes([index]) + piece, timeout=5.0)
        if r[0] != 0: sys.exit(f"fragment {n} refused: {r.hex()}")
    print(f"firmware {fw_version:#010x} sent for ROM version {rom_version}: {len(data)} bytes in {fragments} pieces")
    v = a.version()
    print("version now: rev %(hci_rev)#06x subver %(lmp_subver)#06x" % v)

if __name__ == "__main__":
    a = Adapter()
    what = sys.argv[1] if len(sys.argv) > 1 else "info"
    if what == "info": info(a)
    elif what == "scan": info(a); scan(a)
    elif what == "load": load(a, sys.argv[2], sys.argv[3])
    usb.util.release_interface(a.dev, 0)
