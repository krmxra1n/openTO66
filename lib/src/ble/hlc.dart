/// HLc: 8 bayt başlıklı, parçalı (çok bloklu) BLE paketi.
///
/// Belge: docs/BLUETOOTH.md
///
/// ## GİDEN başlık (app → car) — CANLI HCI İLE DOĞRULANDI
///
/// | Offset | Boyut | Alan |
/// |---:|---:|---|
/// | 0 | 1 | komut/mesaj id |
/// | 1 | 1 | currentBlock (1 tabanlı) |
/// | 2 | 2 | dataLength  (bu bloktaki payload), LE16 |
/// | 4 | 2 | totalLength (parçalanmamış mesaj), LE16 |
/// | 6 | 2 | totalBlocks, LE16 |
///
/// ## GELEN başlık (car → app) — ASİMETRİ, CANLI TEST EDİLMEDİ
///
/// Statik analizde gelen paketin offset 2–3 alanı
/// **totalLength**, offset 4–5 alanı **dataLength** olarak okunuyor; yani giden
/// sıranın TERSİ. Tek blokta `dataLength == totalLength` olduğundan fark
/// görünmez. Canlı yakalamada gelen tüm HLc mesajları (0x21 65 B, 0x22 80 B,
/// 0x26 85 B, 0x27 10 B) tek blokluydu → gelen çoklu-blok alan sırası
/// DOĞRULANMADI. Bu nedenle:
///   * [HlcCodec.parseHeader] varsayılan olarak statik (asimetrik) sırayı okur,
///   * [HlcIncomingFieldOrder.symmetricLikeOutgoing] ile giden sıra seçilebilir,
///   * yanlış sıra seçilirse `dataLength != data.length` doğrulaması AÇIK hata
///     verir (sessizce yanlış birleştirme olmaz).
///
/// ## Doğrulama kuralları (statik)
///
///  1. değerler >= 1 olmalı ("Some values cant be so low or negative")
///  2. `dataLength == data.length`
///  3. `totalLength >= dataLength`
///  4. `totalBlocks >= currentBlock`
///  5. `dataLength == totalLength` ⇔ `currentBlock == totalBlocks`
///  6. `totalBlocks == 1` ⇒ `dataLength == totalLength`
///
/// ### Kural 5 hakkında not (yorum — DOĞRULANMADI)
/// Kural 5 blok-başına (per-paket) düz okunursa canlı yakalamayla ÇELİŞİR:
/// 0x21 ikinci blok `currentBlock == totalBlocks == 2` iken `dataLength=8`,
/// `totalLength=247`'dir. Bu yüzden iki yönün uygulanışı şöyledir:
///  * paket başına (`validatePacket`): `dataLength == totalLength` ⇒ son blok
///    (ve tek blok ⇒ eşitlik, kural 6);
///  * birikimli (`HlcReassembler`): "o ana kadar alınan toplam bayt ==
///    totalLength" ⇔ "currentBlock == totalBlocks" (uygulamadaki "Total length
///    cannot be completed without this being the last packet and vice versa").
library;

import 'dart:typed_data';

import '../core/app_config.dart';
import 'ble_errors.dart';

/// Gelen (car → app) HLc başlığında offset 2–5 alan sırası.
enum HlcIncomingFieldOrder {
  /// Statik analiz: offset 2–3 = totalLength, 4–5 = dataLength (ASİMETRİK).
  staticAsymmetric,

  /// Giden sıra: offset 2–3 = dataLength, 4–5 = totalLength. Canlı çoklu-blok
  /// gelen trafik gözlenirse seçilebilsin diye var; varsayılan DEĞİLDİR.
  symmetricLikeOutgoing,
}

/// HLc başlık alanları.
class HlcHeader {
  const HlcHeader({
    required this.command,
    required this.currentBlock,
    required this.dataLength,
    required this.totalLength,
    required this.totalBlocks,
  });

  final int command;
  final int currentBlock;
  final int dataLength;
  final int totalLength;
  final int totalBlocks;

  @override
  bool operator ==(Object other) =>
      other is HlcHeader &&
      other.command == command &&
      other.currentBlock == currentBlock &&
      other.dataLength == dataLength &&
      other.totalLength == totalLength &&
      other.totalBlocks == totalBlocks;

  @override
  int get hashCode =>
      Object.hash(command, currentBlock, dataLength, totalLength, totalBlocks);

  @override
  String toString() =>
      'HlcHeader(cmd=0x${command.toRadixString(16)}, block=$currentBlock/'
      '$totalBlocks, dataLength=$dataLength, totalLength=$totalLength)';
}

/// Ayrıştırılmış tek HLc paketi (başlık + o bloğun payload'ı).
class HlcPacket {
  const HlcPacket(this.header, this.data);

  final HlcHeader header;
  final Uint8List data;
}

/// Birleştirilmiş (tüm blokları alınmış) HLc mesajı.
class HlcMessage {
  const HlcMessage(this.command, this.payload);

  final int command;
  final Uint8List payload;
}

/// HLc kodlayıcı/çözücü.
class HlcCodec {
  HlcCodec._();

  /// Başlık uzunluğu (8 bayt).
  static const int headerLength = BleGatt.hlcHeaderLength;

  /// `currentBlock` tek bayt olduğundan en fazla 255 blok.
  static const int maxBlocks = 0xFF;

  /// LE16 alanların üst sınırı.
  static const int maxLength = 0xFFFF;

  /// Asgari ATT MTU (BLE 4.0).
  static const int minMtu = 23;

  /// [payload]'ı HLc bloklarına böler. Blok payload boyutu `mtu - 8`
  /// (varsayılan 247 → 239). Her eleman başlık dahil yazılacak GATT değeridir.
  ///
  /// Boş payload reddedilir (uygulamadaki "values cant be so low" kuralı).
  static List<Uint8List> encode(
    int command,
    Uint8List payload, {
    int mtu = BleGatt.attMtu,
  }) {
    if (!BleMsg.isHlc(command)) {
      throw HlcException(
        'Komut 0x${command.toRadixString(16)} HLc aralığında (0x21–0x2F) değil.',
      );
    }
    if (mtu < minMtu) {
      throw HlcException('MTU $minMtu değerinden küçük olamaz.');
    }
    if (payload.isEmpty) {
      throw const HlcException('Boş payload gönderilemez.');
    }
    if (payload.length > maxLength) {
      throw const HlcException(
        'Payload 65535 baytı aşamaz (LE16 totalLength).',
      );
    }
    final blockSize = mtu - headerLength;
    final totalBlocks = (payload.length + blockSize - 1) ~/ blockSize;
    if (totalBlocks > maxBlocks) {
      throw const HlcException('Blok sayısı 255 değerini aşıyor.');
    }

    final packets = <Uint8List>[];
    for (var i = 0; i < totalBlocks; i++) {
      final start = i * blockSize;
      final end = (start + blockSize < payload.length)
          ? start + blockSize
          : payload.length;
      final chunk = Uint8List.sublistView(payload, start, end);
      final header = HlcHeader(
        command: command,
        currentBlock: i + 1,
        dataLength: chunk.length,
        totalLength: payload.length,
        totalBlocks: totalBlocks,
      );
      validatePacket(header, chunk.length);
      final out = Uint8List(headerLength + chunk.length);
      out.setRange(0, headerLength, encodeHeader(header));
      out.setRange(headerLength, out.length, chunk);
      packets.add(out);
    }
    return packets;
  }

  /// GİDEN başlığı yazar:
  /// `[command, currentBlock, dataLength LE16, totalLength LE16, totalBlocks LE16]`.
  static Uint8List encodeHeader(HlcHeader h) {
    _checkByte(h.command, 'command');
    _checkByte(h.currentBlock, 'currentBlock');
    _checkU16(h.dataLength, 'dataLength');
    _checkU16(h.totalLength, 'totalLength');
    _checkU16(h.totalBlocks, 'totalBlocks');
    final b = Uint8List(headerLength);
    final bd = ByteData.sublistView(b);
    bd.setUint8(0, h.command);
    bd.setUint8(1, h.currentBlock);
    bd.setUint16(2, h.dataLength, Endian.little);
    bd.setUint16(4, h.totalLength, Endian.little);
    bd.setUint16(6, h.totalBlocks, Endian.little);
    return b;
  }

  /// GELEN başlığı okur (car → app).
  ///
  /// DİKKAT (asimetri): [HlcIncomingFieldOrder.staticAsymmetric] altında
  /// offset 2–3 = **totalLength**, offset 4–5 = **dataLength**. [encodeHeader]
  /// ise tam tersini yazar. Bkz. kütüphane başlığı.
  static HlcHeader parseHeader(
    Uint8List bytes, {
    HlcIncomingFieldOrder order = HlcIncomingFieldOrder.staticAsymmetric,
  }) {
    if (bytes.length < headerLength) {
      throw const HlcException('Illegal Argument, Message too short!');
    }
    final bd = ByteData.sublistView(bytes);
    final w1 = bd.getUint16(2, Endian.little);
    final w2 = bd.getUint16(4, Endian.little);
    final asym = order == HlcIncomingFieldOrder.staticAsymmetric;
    return HlcHeader(
      command: bd.getUint8(0),
      currentBlock: bd.getUint8(1),
      totalLength: asym ? w1 : w2,
      dataLength: asym ? w2 : w1,
      totalBlocks: bd.getUint16(6, Endian.little),
    );
  }

  /// [encodeHeader]'ın tersi (GİDEN düzen) — yalnızca kendi ürettiğimiz
  /// paketleri geri okumak / testler için. Araçtan gelen veride KULLANILMAZ.
  static HlcHeader parseOutgoingHeader(Uint8List bytes) =>
      parseHeader(bytes, order: HlcIncomingFieldOrder.symmetricLikeOutgoing);

  /// GELEN ham GATT değerini (başlık + payload) paket olarak çözer ve doğrular.
  static HlcPacket parsePacket(
    Uint8List raw, {
    HlcIncomingFieldOrder order = HlcIncomingFieldOrder.staticAsymmetric,
  }) {
    final header = parseHeader(raw, order: order);
    final data = Uint8List.fromList(raw.sublist(headerLength));
    validatePacket(header, data.length);
    return HlcPacket(header, data);
  }

  /// Paket başına statik doğrulama kuralları (kütüphane başlığına bakın).
  /// İhlalde [HlcException] fırlatır.
  static void validatePacket(HlcHeader h, int actualDataLength) {
    if (!BleMsg.isHlc(h.command)) {
      throw HlcException(
        'wrong Ble Message class: 0x${h.command.toRadixString(16)}',
      );
    }
    if (h.currentBlock < 1 ||
        h.totalBlocks < 1 ||
        h.dataLength < 1 ||
        h.totalLength < 1) {
      throw const HlcException('Some values cant be so low or negative');
    }
    if (h.dataLength != actualDataLength) {
      throw const HlcException(
        "Length of claimed Data and actual data don't match",
      );
    }
    if (h.totalLength < h.dataLength) {
      throw const HlcException('Total Length is below packet length');
    }
    if (h.totalBlocks < h.currentBlock) {
      throw const HlcException('Total Blocks is below current block');
    }
    if (h.totalBlocks == 1 && h.dataLength != h.totalLength) {
      throw const HlcException("can't be only block with uncompleted data");
    }
    if (h.dataLength == h.totalLength && h.currentBlock != h.totalBlocks) {
      throw const HlcException(
        'Total length cannot be completed without this being the last '
        'packet and vice versa',
      );
    }
  }

  static void _checkByte(int v, String name) {
    if (v < 0 || v > 0xFF) throw HlcException('$name bayt aralığı dışında.');
  }

  static void _checkU16(int v, String name) {
    if (v < 0 || v > 0xFFFF) {
      throw HlcException('$name 16 bit aralığı dışında.');
    }
  }
}

/// Çok bloklu HLc mesajlarını birleştirir (tek yönlü akış başına bir örnek).
///
/// Kurallar: ilk blok `currentBlock == 1` olmalı; sonraki bloklar komut,
/// `totalLength` ve `totalBlocks` değerlerini koruyup `currentBlock` değerini
/// tam 1 artırmalı. Birikimli bayt sayısı `totalLength`'e ancak ve ancak son
/// blokta ulaşmalı. Herhangi bir ihlalde birleştirici SIFIRLANIR ve [HlcException]
/// fırlatılır — otomatik toparlama/yeniden deneme yoktur.
///
/// Zaman aşımı bu sınıfın işi değildir (çağıran yönetir).
class HlcReassembler {
  HlcReassembler({this.order = HlcIncomingFieldOrder.staticAsymmetric});

  /// Gelen başlık alan sırası (bkz. [HlcIncomingFieldOrder]).
  final HlcIncomingFieldOrder order;

  int _command = 0;
  int _totalLength = 0;
  int _totalBlocks = 0;
  int _lastBlock = 0;
  final BytesBuilder _buffer = BytesBuilder(copy: true);

  /// Yarım kalmış bir mesaj var mı?
  bool get inProgress => _lastBlock > 0;

  /// Bekleyen yarım mesajı atar.
  void reset() {
    _command = 0;
    _totalLength = 0;
    _totalBlocks = 0;
    _lastBlock = 0;
    _buffer.clear();
  }

  /// Ham GATT değerini (başlık + payload) ekler. Mesaj tamamlandıysa döner,
  /// yoksa `null`.
  HlcMessage? addRaw(Uint8List raw) {
    final HlcPacket packet;
    try {
      packet = HlcCodec.parsePacket(raw, order: order);
    } on HlcException {
      reset();
      rethrow;
    }
    return addPacket(packet);
  }

  /// Ayrıştırılmış paketi ekler.
  HlcMessage? addPacket(HlcPacket packet) {
    final h = packet.header;
    try {
      HlcCodec.validatePacket(h, packet.data.length);

      if (_lastBlock == 0) {
        if (h.currentBlock != 1) {
          throw const HlcException('ERROR: missing Packet before');
        }
        _command = h.command;
        _totalLength = h.totalLength;
        _totalBlocks = h.totalBlocks;
      } else {
        if (h.command != _command ||
            h.totalLength != _totalLength ||
            h.totalBlocks != _totalBlocks) {
          throw const HlcException('Packets are incompatible');
        }
        if (h.currentBlock > _lastBlock + 1) {
          throw const HlcException('ERROR: missing Packet before');
        }
        if (h.currentBlock <= _lastBlock) {
          throw const HlcException(
            'Packets are incompatible (tekrar/sıra dışı blok)',
          );
        }
      }

      _buffer.add(packet.data);
      _lastBlock = h.currentBlock;
      final received = _buffer.length;

      if (received > _totalLength) {
        throw const HlcException('Total Length is below packet length');
      }
      final isLast = h.currentBlock == _totalBlocks;
      final complete = received == _totalLength;
      if (isLast && !complete) {
        throw const HlcException(
          'messageAcknowledgment: last Block but not completed',
        );
      }
      if (complete && !isLast) {
        throw const HlcException(
          'Total length cannot be completed without this being the last '
          'packet and vice versa',
        );
      }
      if (!isLast) return null;

      final message = HlcMessage(_command, _buffer.takeBytes());
      reset();
      return message;
    } on HlcException {
      reset();
      rethrow;
    }
  }
}
