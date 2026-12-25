// Belgelerdeki örnek baytlar ve dosya bağlantıları kodla uyumlu mu?

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/cloud/climate_proto.dart';
import 'package:opento66/src/core/app_config.dart';

/// Windows'ta indirilen dosyanın satır sonları da kabul edilir.
String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

String _hex(Iterable<int> b) =>
    b.map((v) => v.toRadixString(16).padLeft(2, '0')).join(' ');

/// Markdown başlığının GitHub'daki bağlantı adı.
String _slug(String heading) => heading
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}\s_-]', unicode: true), '')
    .trim()
    .replaceAll(' ', '-');

void main() {
  test('BLUETOOTH.md örnek baytları', () {
    final doc = _read('docs/BLUETOOTH.md');
    String header(int id, int length, int block) =>
        _hex(HlcCodec.encode(id, Uint8List(length))[block].take(8));
    for (final bytes in [
      _hex(
        IlcCodec.encode(const IlcMessage.request(BleMsg.requestPermissionCmd)),
      ),
      _hex(
        IlcCodec.encode(
          const IlcMessage.request(BleMsg.requestSignedChallenge, u32: 0),
        ),
      ),
      _hex(
        IlcCodec.encode(
          const IlcMessage.complete(
            BleMsg.requestSamAppStatus,
            payloadLength: BleMessageSizes.carStatusMsg,
          ),
        ),
      ),
      header(BleMsg.userCertificateMsg, 247, 0),
      header(BleMsg.userCertificateMsg, 247, 1),
      header(BleMsg.appUserCmdMsg, BleMessageSizes.command, 0),
      _hex(
        buildCmdTime(CarCommand.doorClose, DateTime.utc(2026, 1, 2, 3, 4, 5)),
      ),
    ]) {
      expect(doc, contains('`$bytes`'));
    }
    for (final c in CarCommand.supported) {
      final hex = c.toRadixString(16).toUpperCase().padLeft(2, '0');
      expect(doc, contains('| `0x$hex` |'));
    }
  });

  test('BULUT.md klima komutu örneği', () {
    final doc = _read('docs/BULUT.md');
    final frame = grpcFrame(
      encodeClimateControlCommandRequest(
        vin: 'TESTVIN0000000001',
        activate: true,
        temperatureC: 22,
      ),
    );
    final block = RegExp(r'```text\n([\s\S]*?)```').firstMatch(doc)!.group(1)!;
    expect(block.trim().replaceAll('\n', ' '), _hex(frame));
  });

  test('belgelerdeki dosya ve başlık bağlantıları geçerli', () {
    final docs = [
      File('README.md'),
      File('CONTRIBUTING.md'),
      File('SECURITY.md'),
      File('CODE_OF_CONDUCT.md'),
      File('ios/OpenTo66Watch/README.md'),
      File('wear/README.md'),
      ...Directory('docs')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.md')),
    ];
    for (final f in docs) {
      final text = _read(f.path);
      for (final m in RegExp(r'\]\(([^)]+)\)|src="([^"]+)"').allMatches(text)) {
        final link = m.group(1) ?? m.group(2)!;
        if (link.startsWith('http')) continue;
        final parts = link.split('#');
        final target = parts.first.isEmpty
            ? f.path
            : f.parent.uri.resolve(parts.first).toFilePath();
        expect(
          FileSystemEntity.typeSync(target),
          isNot(FileSystemEntityType.notFound),
          reason: '${f.path}: $link',
        );
        if (parts.length < 2) continue;
        final headings = RegExp(
          r'^#+ (.+)$',
          multiLine: true,
        ).allMatches(_read(target)).map((h) => _slug(h.group(1)!));
        expect(headings, contains(parts[1]), reason: '${f.path}: $link');
      }
    }
  });
}
