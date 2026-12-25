"""Emülatörün sanal Bluetooth'unda (netsim) sahte araç. Gerçek araca hiçbir şey göndermez.

kullanım: araba.py [--api dosya.json] [--eslesme] [--tasima android-netsim]
Aracın adı ve GATT kimlikleri API dosyasındaki `bluetooth` bölümünden okunur;
verilmezse docs/api-ornek.json kullanılır (uygulamanın örnek oturumu da öyledir).
Olaylar olay.txt'ye yazılır: her komut bir satır, imzası doğrulanarak.
"""
import argparse, asyncio, json, pathlib, struct, sys, time
from bumble.core import AdvertisingData
from bumble.device import Device, DeviceConfiguration
from bumble.gatt import Service, Characteristic, CharacteristicValue
from bumble.hci import Address
from bumble.pairing import PairingConfig, PairingDelegate
from bumble.transport import open_transport
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils

ORNEK = pathlib.Path(__file__).resolve().parents[3] / "docs" / "api-ornek.json"

def log(*a):
    s = time.strftime("%H:%M:%S") + (".%03d " % (time.time() % 1 * 1000)) + " ".join(map(str, a))
    print(s, flush=True); open("olay.txt", "a", encoding="utf-8").write(s + "\n")

class Araba:
    def __init__(self, device, sam):
        self.d, self.sam, self.counter = device, sam, 0
        self.status = bytearray([1, 1, 1] + [0] * 9 + [1, 1, 3])
        self.reset()

    def reset(self):
        self.status[2], self.status[7] = 1, 0; self.key = None; self.watch_challenge = b""; self.beat = None; self.buf = {}

    # -- araç → saat
    async def notify(self, ch, data):
        if self.d.gatt_server: await self.d.notify_subscribers(ch, data)
    def later(self, coro): asyncio.get_running_loop().create_task(coro)
    async def ilc(self, cmd, state=0, u16=0, u32=1): await self.notify(self.cmd, struct.pack("<BBHI", cmd, state, u16, u32))
    async def hlc(self, cmd, payload, ch=None):
        await self.notify(ch or self.cmd, struct.pack("<BBHHH", cmd, 1, len(payload), len(payload), 1) + payload)
    def signed(self, data):
        self.counter += 1
        body = bytes(data) + self.counter.to_bytes(6, "little")
        r, s = utils.decode_dss_signature(self.sam.sign(body, ec.ECDSA(hashes.SHA256())))
        return body + r.to_bytes(32, "big") + s.to_bytes(32, "big")
    def verified(self, payload):
        body, sig = payload[:-64], payload[-64:]
        try:
            self.key.verify(utils.encode_dss_signature(int.from_bytes(sig[:32], "big"), int.from_bytes(sig[32:], "big")), body, ec.ECDSA(hashes.SHA256()))
            return True
        except (InvalidSignature, AttributeError): return False

    # -- saat → araç
    def written(self, which):
        def on_write(conn, v): self.later(self.receive(which, bytes(v)))
        return on_write
    async def receive(self, which, v):
        if 0x10 <= v[0] <= 0x1F: return await self.on_ilc(which, *struct.unpack("<BBHI", v))
        cmd, block, dlen, total, blocks = struct.unpack("<BBHHH", v[:8]); data = v[8:]
        if dlen != len(data): return log("HATA: blok uzunluğu", dlen, len(data))
        self.buf[cmd] = (b"" if block == 1 else self.buf.get(cmd, b"")) + data
        last, state = block == blocks, 2 if block == blocks else 1
        whole = self.buf[cmd]
        if cmd == 0x21:
            if last:
                self.key = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), whole[54:119]); log("sertifika alındı", len(whole))
            await self.ilc(0x10, state, len(data), 0)
        elif cmd == 0x22:
            if last: log("saatin imzası", "GEÇERLİ" if self.verified(whole) else "GEÇERSİZ")
            await self.ilc(0x11, state, len(data), 0)
        elif cmd == 0x27: self.watch_challenge = whole
        elif cmd == 0x23 and last:
            log("KOMUT 0x%02x" % whole[0], "imza", "GEÇERLİ" if self.verified(whole) else "GEÇERSİZ")
            await self.ilc(0x12, 2, len(whole), 1); self.later(self.apply(whole[0]))
    async def on_ilc(self, which, cmd, state, u16, u32):
        if (cmd, state) == (0x10, 0): await self.hlc(0x21, self.sam.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint))
        elif (cmd, state) == (0x10, 2):
            await self.hlc(0x27, bytes(range(1, 11))); await self.ilc(0x11)
        elif (cmd, state) == (0x11, 0): await self.hlc(0x22, self.signed(self.watch_challenge))
        elif (cmd, state) == (0x11, 2):
            log("el sıkışma bitti"); self.beat = self.beat or asyncio.create_task(self.heartbeat())
        elif cmd == 0x13: await self.hlc(0x27, bytes(range(11, 21)))
    async def apply(self, c):
        await asyncio.sleep(1)
        if c in (1, 2): self.status[2] = c
        if c in (4, 5): self.status[7] = 5 - c
    async def heartbeat(self):
        while True:
            await self.hlc(0x26, self.signed(self.status), self.sts); await asyncio.sleep(0.8)
    def subscribed(self, connection, notify, indicate):
        log("durum bildirimi", "açık" if notify else "kapalı")
        if notify and not self.beat: self.later(self.ilc(0x10))

async def main():
    p = argparse.ArgumentParser(); p.add_argument("--eslesme", action="store_true"); p.add_argument("--tasima", default="android-netsim"); p.add_argument("--adres", default="F0:F1:F2:F3:F4:F5"); p.add_argument("--api", default=ORNEK)
    a = p.parse_args()
    ble = json.load(open(a.api, encoding="utf-8"))["bluetooth"]; AD = ble["namePrefix"].rstrip() + " DEMO"
    try: pem = open("sam.pem", "rb").read(); sam = serialization.load_pem_private_key(pem, None)
    except FileNotFoundError:
        sam = ec.generate_private_key(ec.SECP256R1())
        open("sam.pem", "wb").write(sam.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    async with await open_transport(a.tasima) as t:
        d = Device.from_config_with_hci(DeviceConfiguration(name=AD, address=Address(a.adres), keystore="JsonKeyStore:anahtarlar.json"), t.source, t.sink)
        car = Araba(d, sam); P, X = Characteristic.Properties, Characteristic.Permissions if hasattr(Characteristic, "Permissions") else None
        izin = "WRITEABLE,WRITE_REQUIRES_ENCRYPTION,WRITE_REQUIRES_AUTHENTICATION" if a.eslesme else "WRITEABLE"
        car.cmd = Characteristic(ble["command"], P.WRITE | P.NOTIFY, izin, CharacteristicValue(write=car.written("komut")))
        car.sts = Characteristic(ble["status"], P.WRITE | P.NOTIFY, izin, CharacteristicValue(write=car.written("durum")))
        car.sts.on("subscription", car.subscribed)
        d.add_service(Service(ble["service"], [car.cmd, car.sts]))
        if a.eslesme:
            # Sabit adresle yayın yapılıyor; kimlik anahtarı verilseydi saat gizli adres beklerdi.
            K = PairingDelegate.KeyDistribution.DISTRIBUTE_ENCRYPTION_KEY
            class Kod(PairingDelegate):
                async def display_number(self, number, digits=6): log("EŞLEŞME KODU %06d" % number)
            d.pairing_config_factory = lambda c: PairingConfig(sc=True, mitm=True, bonding=True, delegate=Kod(PairingDelegate.IoCapability.DISPLAY_OUTPUT_ONLY, PairingDelegate.DEFAULT_KEY_DISTRIBUTION, K))
        async def ltk(handle, rand, ediv, asil=d.host.long_term_key_provider):
            # Saat her bağlantıda gizli adres kullanır; tek saat olduğundan kayıtlı anahtar onundur.
            if key := await asil(handle, rand, ediv): return key
            try: kayit = json.load(open("anahtarlar.json"))
            except FileNotFoundError: return None
            return next((bytes.fromhex(k["ltk"]["value"]) for ad in kayit.values() for k in ad.values()), None)
        d.host.long_term_key_provider = ltk
        def connected(c):
            log("bağlandı"); car.reset()
            c.on("disconnection", lambda r: (log("koptu", r), car.beat and car.beat.cancel(), car.reset(), car.later(adv())))
            c.on("connection_att_mtu_update", lambda: log("MTU", c.att_mtu))
            c.on("pairing", lambda k: log("eşleşti")); c.on("pairing_failure", lambda r: log("eşleşme olmadı", r))
        async def adv():
            await d.start_advertising(advertising_data=bytes(AdvertisingData([(AdvertisingData.COMPLETE_LOCAL_NAME, AD.encode()), (AdvertisingData.FLAGS, b"\x06")])), auto_restart=False)
            log("yayında:", AD)
        d.on("connection", connected)
        await d.power_on(); await adv(); await t.source.wait_for_termination()

asyncio.run(main())
