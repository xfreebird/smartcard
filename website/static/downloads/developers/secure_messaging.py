"""Secure messaging for one card session, small enough to read in one sitting.

python -m pip install cryptography
python secure_messaging.py            # prints the worked example of the handbook

The keys below are made up. A real session derives new ones each time.
"""
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives.cmac import CMAC


def aes(key, mode, data, decrypt=False):
    cipher = Cipher(algorithms.AES(key), mode)
    work = cipher.decryptor() if decrypt else cipher.encryptor()
    return work.update(data) + work.finalize()


def pad(data):
    """ISO 9797-1 method 2: one 80 byte, then zeros up to a full block."""
    return data + b"\x80" + bytes(-(len(data) + 1) % 16)


def tlv(tag, value):
    size = len(value)
    length = bytes([size]) if size < 128 else bytes([0x81, size]) if size < 256 else bytes([0x82, size >> 8, size & 255])
    return bytes([tag]) + length + value


class Channel:
    def __init__(self, enc, mac, counter):
        self.enc, self.mac, self.counter = enc, mac, int.from_bytes(counter, "big")

    def step(self):
        """The counter moves for every command and for every answer."""
        self.counter = (self.counter + 1) % (1 << 128)
        return self.counter.to_bytes(16, "big")

    def seal(self, message):
        work = CMAC(algorithms.AES(self.mac))
        work.update(pad(message))
        return work.finalize()[:8]

    def wrap(self, cla, ins, p1, p2, data=b"", le=None):
        counter = self.step()
        header = bytes([cla | 0x0C, ins, p1, p2])
        body = b""
        if data:
            iv = aes(self.enc, modes.ECB(), counter)
            hidden = aes(self.enc, modes.CBC(iv), pad(data))
            body += tlv(0x87, b"\x01" + hidden) if ins % 2 == 0 else tlv(0x85, hidden)
        if le is not None:
            body += tlv(0x97, bytes([le]))
        body += tlv(0x8E, self.seal(counter + pad(header) + body))
        if len(body) > 255:
            return header + bytes([0, len(body) >> 8, len(body) & 255]) + body + b"\x00\x00"
        return header + bytes([len(body)]) + body + b"\x00"

    def unwrap(self, answer):
        """Take the answer without its two outer status bytes. Return the data and the protected status."""
        counter = self.step()
        parts, at = [], 0
        while at < len(answer):
            tag, size, at = answer[at], answer[at + 1], at + 2
            if size > 0x80:
                more = size - 0x80
                size, at = int.from_bytes(answer[at:at + more], "big"), at + more
            parts.append((tag, answer[at:at + size]))
            at += size
        if at != len(answer):
            raise ValueError("cut answer")
        if [tag for tag, _ in parts] not in ([0x99, 0x8E], [0x87, 0x99, 0x8E], [0x85, 0x99, 0x8E]):
            raise ValueError("unexpected answer")
        if self.seal(counter + answer[:-10]) != parts[-1][1]:
            raise ValueError("wrong MAC: throw the session away")
        data = b""
        if parts[0][0] != 0x99:
            hidden = parts[0][1][1:] if parts[0][0] == 0x87 else parts[0][1]
            iv = aes(self.enc, modes.ECB(), counter)
            data = aes(self.enc, modes.CBC(iv), hidden, decrypt=True).rstrip(b"\x00")
            if data[-1:] != b"\x80":
                raise ValueError("wrong padding")
            data = data[:-1]
        return data, parts[-2][1]


def example():
    channel = Channel(bytes(range(0x00, 0x20)), bytes(range(0x20, 0x40)), bytes(16))
    return channel.wrap(0x00, 0xA4, 0x00, 0x0C, bytes.fromhex("3F00"), 0x00)


if __name__ == "__main__":
    print(example().hex(" ").upper())
