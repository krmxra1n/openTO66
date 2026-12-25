/// ILc: sabit 8 baytlık kısa istek / ACK mesajı (komut 0x10–0x1F).
///
/// Kaynak: canlı HCI gözlemleri.
///
/// | Offset | Boyut | Alan |
/// |---:|---:|---|
/// | 0 | 1 | komut id (0x10–0x1F) |
/// | 1 | 1 | ackState: 0 FIRST_PACK_WAITING, 1 PRE_PACK_RECEIVED, 2 PACK_COMPLETE |
/// | 2 | 2 | u16 LE — ACK'te paket payload uzunluğu (canlı DOĞRULANDI) |
/// | 4 | 4 | u32 LE — akış denetimi; app ACK'lerinde 0, isteklerde 1/0 (canlı HCI) |
///
/// Örnekler:
///  * app → car istek: `13 00 00 00 01 00 00 00`
///  * car → app ACK:   `12 02 52 00 01 00 00 00` (state=2, len=82, u32=1)
///  * app → car ACK:   `14 02 55 00 00 00 00 00` (state=2, len=85, u32=0)
library;

import 'dart:typed_data';

import '../core/app_config.dart';
import 'ble_errors.dart';

/// ILc `ackState` değerleri.
class IlcAckState {
  IlcAckState._();

  static const int firstPackWaiting = 0;
  static const int prePackReceived = 1;
  static const int packComplete = 2;

  static bool isValid(int v) => v >= firstPackWaiting && v <= packComplete;
}

/// Sabit 8 baytlık ILc mesajı.
class IlcMessage {
  const IlcMessage({
    required this.command,
    required this.ackState,
    required this.u16,
    required this.u32,
  });

  /// Boş istek (state 0, uzunluk 0) — `0x13` komut izni isteği gibi.
  /// `u32` canlı gözleme göre 1'dir.
  const IlcMessage.request(this.command, {this.u32 = 1})
    : ackState = IlcAckState.firstPackWaiting,
      u16 = 0;

  /// Alınan HLc mesajı için PACK_COMPLETE ACK'i.
  ///
  /// [pendingCommand] ILc istek id'si (0x10–0x1F) — örn. 0x21 için 0x10, 0x22
  /// için 0x11, 0x26 için 0x14. [payloadLength] alınan mesajın payload
  /// uzunluğu. Resmî uygulamanın canlı HCI kaydında app→car PACK_COMPLETE
  /// ACK'lerinin tamamında `u32=0` gözlendi (65/74/80/85 B).
  const IlcMessage.complete(
    this.command, {
    required int payloadLength,
    this.u32 = 0,
  }) : ackState = IlcAckState.packComplete,
       u16 = payloadLength;

  final int command;
  final int ackState;
  final int u16;
  final int u32;

  @override
  bool operator ==(Object other) =>
      other is IlcMessage &&
      other.command == command &&
      other.ackState == ackState &&
      other.u16 == u16 &&
      other.u32 == u32;

  @override
  int get hashCode => Object.hash(command, ackState, u16, u32);

  @override
  String toString() =>
      'IlcMessage(cmd=0x${command.toRadixString(16)}, ackState=$ackState, '
      'u16=$u16, u32=$u32)';
}

/// ILc kodlayıcı/çözücü.
class IlcCodec {
  IlcCodec._();

  static const int length = 8;

  /// 8 baytlık GATT değerine çevirir.
  static Uint8List encode(IlcMessage m) {
    if (!BleMsg.isIlc(m.command)) {
      throw IlcException(
        'Komut 0x${m.command.toRadixString(16)} ILc aralığında (0x10–0x1F) değil.',
      );
    }
    if (!IlcAckState.isValid(m.ackState)) {
      throw const IlcException('ackState 0, 1 veya 2 olmalı.');
    }
    if (m.u16 < 0 || m.u16 > 0xFFFF) {
      throw const IlcException('u16 alanı 16 bit aralığı dışında.');
    }
    if (m.u32 < 0 || m.u32 > 0xFFFFFFFF) {
      throw const IlcException('u32 alanı 32 bit aralığı dışında.');
    }
    final b = Uint8List(length);
    final bd = ByteData.sublistView(b);
    bd.setUint8(0, m.command);
    bd.setUint8(1, m.ackState);
    bd.setUint16(2, m.u16, Endian.little);
    bd.setUint32(4, m.u32, Endian.little);
    return b;
  }

  /// 8 baytlık GATT değerini çözer. Uzunluk 8 değilse, komut ILc aralığında
  /// değilse ya da ackState 0/1/2 dışındaysa [IlcException].
  static IlcMessage decode(Uint8List bytes) {
    if (bytes.length != length) {
      throw const IlcException('Illegal Argument, Message not 8 Bytes long');
    }
    final bd = ByteData.sublistView(bytes);
    final command = bd.getUint8(0);
    if (!BleMsg.isIlc(command)) {
      throw IlcException(
        'wrong Ble Message class: 0x${command.toRadixString(16)}',
      );
    }
    final ackState = bd.getUint8(1);
    if (!IlcAckState.isValid(ackState)) {
      throw const IlcException('Unknown Message Status');
    }
    return IlcMessage(
      command: command,
      ackState: ackState,
      u16: bd.getUint16(2, Endian.little),
      u32: bd.getUint32(4, Endian.little),
    );
  }
}
