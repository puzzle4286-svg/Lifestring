import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:time_tracker/services/sticky/sticky_protocol.dart';

void main() {
  test('crc16 matches the CCITT-FALSE check value', () {
    expect(crc16(Uint8List.fromList('123456789'.codeUnits)), 0x29B1);
  });

  test('HELLO encodes to the golden frame', () {
    final bytes = encodeFrame(
      const Hello(utc: 0x01020304, tzMinutes: 60, lastAckedSeq: 5),
    );
    expect(bytes, hexBytes('a5010a00040302013c0005000000b15f'));
  });

  group('round trips', () {
    final messages = <StickyMessage>[
      const Hello(utc: 1766000000, tzMinutes: -330, lastAckedSeq: 0xFFFFFFFF),
      const StickyEvent(
        seq: 7,
        ts: 1766000100,
        kind: EventKind.checkbox,
        flag: 1,
        key: 0xDEADBEEF,
      ),
      const StickyEvent(
        seq: 8,
        ts: 0,
        kind: EventKind.activity,
        flag: 0,
        key: 3,
      ),
      const EventsDone(lastSeq: 8, count: 2),
      const Ack(seq: 8),
      const StateBegin(
        activeActivityId: 3,
        activityCount: 8,
        year: 2026,
        month: 12,
        day: 17,
        itemCount: 2,
      ),
      const StateActivity(index: 2, id: 9, name: 'Study'),
      const StateIcon(index: 3, width: 8, height: 2, bits: [0xFF, 0x81]),
      const StateItem(key: 42, done: true, text: 'Zażółć gęślą jaźń 勉強'),
      const StateEnd(),
    ];
    for (final m in messages) {
      test('${m.runtimeType} ${messages.indexOf(m)}', () {
        final decoder = FrameDecoder()..add(encodeFrame(m));
        expect(decoder.takeMessages().single, equalsMessage(m));
      });
    }
  });

  test('StateIcon golden bytes (shared with the firmware host test)', () {
    expect(
      encodeFrame(
        const StateIcon(index: 3, width: 8, height: 2, bits: [0xFF, 0x81]),
      ),
      [0xa5, 0x09, 0x05, 0x00, 0x03, 0x08, 0x02, 0xff, 0x81, 0xb7, 0x96],
    );
  });

  group('FrameDecoder', () {
    test('reassembles a frame fed one byte at a time', () {
      final bytes = encodeFrame(
        const StateItem(key: 1, done: false, text: 'Walk'),
      );
      final decoder = FrameDecoder();
      final out = <StickyMessage>[];
      for (final b in bytes) {
        decoder.add(Uint8List.fromList([b]));
        out.addAll(decoder.takeMessages());
      }
      expect(out, hasLength(1));
    });

    test('skips garbage before a frame and decodes back-to-back frames', () {
      final decoder = FrameDecoder()
        ..add(Uint8List.fromList([0x00, 0x13, 0xA5, 0xFF]))
        ..add(encodeFrame(const Ack(seq: 1)))
        ..add(encodeFrame(const Ack(seq: 2)));
      final seqs = decoder
          .takeMessages()
          .cast<Ack>()
          .map((a) => a.seq)
          .toList();
      expect(seqs, [1, 2]);
    });

    test('drops a frame with a bad CRC and recovers on the next one', () {
      final bad = Uint8List.fromList(encodeFrame(const Ack(seq: 9)));
      bad[bad.length - 1] ^= 0xFF;
      final decoder = FrameDecoder()
        ..add(bad)
        ..add(encodeFrame(const Ack(seq: 10)));
      expect(decoder.takeMessages().cast<Ack>().map((a) => a.seq), [10]);
    });

    test('ignores frames of an unknown type', () {
      final unknown = buildFrame(0x7E, Uint8List.fromList([1, 2, 3]));
      final decoder = FrameDecoder()
        ..add(unknown)
        ..add(encodeFrame(const Ack(seq: 4)));
      expect(decoder.takeMessages().cast<Ack>().single.seq, 4);
    });

    test('rejects an oversized length instead of waiting forever', () {
      final decoder = FrameDecoder()
        ..add(Uint8List.fromList([0xA5, 0x01, 0xFF, 0xFF]))
        ..add(encodeFrame(const Ack(seq: 5)));
      expect(decoder.takeMessages().cast<Ack>().single.seq, 5);
    });
  });
}

Uint8List hexBytes(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

Matcher equalsMessage(StickyMessage expected) => predicate<StickyMessage>(
  (actual) =>
      actual.runtimeType == expected.runtimeType &&
      encodeFrame(actual).join(',') == encodeFrame(expected).join(','),
  'is the same message as $expected',
);
