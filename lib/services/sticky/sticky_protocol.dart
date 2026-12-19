/// Wire format between Lifestring and the Sticky firmware. Byte layout: see STICKY_PROTOCOL.md.
library;

import 'dart:convert';
import 'dart:typed_data';

const int _sync = 0xA5;
const int maxPayload = 480;

/// CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF).
int crc16(List<int> data) {
  var crc = 0xFFFF;
  for (final b in data) {
    crc ^= b << 8;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 0x8000) != 0
          ? ((crc << 1) ^ 0x1021) & 0xFFFF
          : (crc << 1) & 0xFFFF;
    }
  }
  return crc;
}

enum EventKind {
  checkbox(1),
  activity(2);

  const EventKind(this.code);
  final int code;
}

sealed class StickyMessage {
  const StickyMessage();
  int get type;
  void write(FrameWriter w);
}

/// Phone -> Sticky: sets the clock and says which events were already applied.
class Hello extends StickyMessage {
  const Hello({
    required this.utc,
    required this.tzMinutes,
    required this.lastAckedSeq,
  });
  final int utc;
  final int tzMinutes;
  final int lastAckedSeq;
  @override
  int get type => 0x01;
  @override
  void write(FrameWriter w) => w
    ..u32(utc)
    ..i16(tzMinutes)
    ..u32(lastAckedSeq);
}

/// Sticky -> phone: one logged tap.
class StickyEvent extends StickyMessage {
  const StickyEvent({
    required this.seq,
    required this.ts,
    required this.kind,
    required this.flag,
    required this.key,
  });
  final int seq;

  /// Unix seconds, 0 when the Sticky's clock was not trusted.
  final int ts;
  final EventKind kind;
  final int flag;
  final int key;
  @override
  int get type => 0x02;
  @override
  void write(FrameWriter w) => w
    ..u32(seq)
    ..u32(ts)
    ..u8(kind.code)
    ..u8(flag)
    ..u32(key);
}

class EventsDone extends StickyMessage {
  const EventsDone({required this.lastSeq, required this.count});
  final int lastSeq;
  final int count;
  @override
  int get type => 0x03;
  @override
  void write(FrameWriter w) => w
    ..u32(lastSeq)
    ..u16(count);
}

class Ack extends StickyMessage {
  const Ack({required this.seq});
  final int seq;
  @override
  int get type => 0x04;
  @override
  void write(FrameWriter w) => w.u32(seq);
}

class StateBegin extends StickyMessage {
  const StateBegin({
    required this.activeActivityId,
    required this.activityCount,
    required this.year,
    required this.month,
    required this.day,
    required this.itemCount,
  });
  final int activeActivityId;
  final int activityCount;

  /// Date of the note the goals come from.
  final int year, month, day;
  final int itemCount;
  @override
  int get type => 0x05;
  @override
  void write(FrameWriter w) => w
    ..u32(activeActivityId)
    ..u8(activityCount)
    ..u16(year)
    ..u8(month)
    ..u8(day)
    ..u16(itemCount);
}

class StateActivity extends StickyMessage {
  const StateActivity({
    required this.index,
    required this.id,
    required this.name,
  });
  final int index;
  final int id;
  final String name;
  @override
  int get type => 0x06;
  @override
  void write(FrameWriter w) => w
    ..u8(index)
    ..u32(id)
    ..text(name);
}

/// An activity's icon as a 1-bit bitmap: rows top to bottom, each `(w + 7) ~/ 8` bytes, most significant bit
/// first, 1 = ink. Sent right after the [StateActivity] of the same grid slot.
class StateIcon extends StickyMessage {
  const StateIcon({
    required this.index,
    required this.width,
    required this.height,
    required this.bits,
  });
  final int index;
  final int width, height;
  final List<int> bits;
  @override
  int get type => 0x09;
  @override
  void write(FrameWriter w) => w
    ..u8(index)
    ..u8(width)
    ..u8(height)
    ..bytes.add(bits);
}

class StateItem extends StickyMessage {
  const StateItem({required this.key, required this.done, required this.text});
  final int key;
  final bool done;
  final String text;
  @override
  int get type => 0x07;
  @override
  void write(FrameWriter w) => w
    ..u32(key)
    ..u8(done ? 1 : 0)
    ..text(text);
}

class StateEnd extends StickyMessage {
  const StateEnd();
  @override
  int get type => 0x08;
  @override
  void write(FrameWriter w) {}
}

class FrameWriter {
  final BytesBuilder bytes = BytesBuilder();
  void u8(int v) => bytes.addByte(v & 0xFF);
  void u16(int v) => bytes.add([v & 0xFF, (v >> 8) & 0xFF]);
  void i16(int v) => u16(v & 0xFFFF);
  void u32(int v) => bytes.add([
    v & 0xFF,
    (v >> 8) & 0xFF,
    (v >> 16) & 0xFF,
    (v >> 24) & 0xFF,
  ]);
  void text(String s) => bytes.add(utf8.encode(s));
}

/// Wraps [payload] as a frame of [type]. Exposed for tests.
Uint8List buildFrame(int type, List<int> payload) {
  assert(payload.length <= maxPayload);
  final body = [type, payload.length & 0xFF, payload.length >> 8, ...payload];
  final crc = crc16(body);
  return Uint8List.fromList([_sync, ...body, crc & 0xFF, crc >> 8]);
}

Uint8List encodeFrame(StickyMessage message) {
  final w = FrameWriter();
  message.write(w);
  return buildFrame(message.type, w.bytes.takeBytes());
}

class _Reader {
  _Reader(this.data);
  final Uint8List data;
  int pos = 0;
  int u8() => data[pos++];
  int u16() => data[pos++] | (data[pos++] << 8);
  int i16() {
    final v = u16();
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  int u32() =>
      data[pos++] |
      (data[pos++] << 8) |
      (data[pos++] << 16) |
      (data[pos++] << 24);
  String rest() => utf8.decode(data.sublist(pos), allowMalformed: true);
}

StickyMessage? _decode(int type, Uint8List payload) {
  try {
    final r = _Reader(payload);
    switch (type) {
      case 0x01:
        return Hello(utc: r.u32(), tzMinutes: r.i16(), lastAckedSeq: r.u32());
      case 0x02:
        final seq = r.u32(),
            ts = r.u32(),
            kind = r.u8(),
            flag = r.u8(),
            key = r.u32();
        final k = EventKind.values.where((e) => e.code == kind);
        if (k.isEmpty) return null;
        return StickyEvent(
          seq: seq,
          ts: ts,
          kind: k.first,
          flag: flag,
          key: key,
        );
      case 0x03:
        return EventsDone(lastSeq: r.u32(), count: r.u16());
      case 0x04:
        return Ack(seq: r.u32());
      case 0x05:
        return StateBegin(
          activeActivityId: r.u32(),
          activityCount: r.u8(),
          year: r.u16(),
          month: r.u8(),
          day: r.u8(),
          itemCount: r.u16(),
        );
      case 0x06:
        return StateActivity(index: r.u8(), id: r.u32(), name: r.rest());
      case 0x07:
        return StateItem(key: r.u32(), done: r.u8() != 0, text: r.rest());
      case 0x08:
        return const StateEnd();
      case 0x09:
        return StateIcon(
          index: r.u8(),
          width: r.u8(),
          height: r.u8(),
          bits: payload.sublist(r.pos),
        );
    }
  } on RangeError {
    return null; // payload shorter than its type needs
  }
  return null;
}

bool _knownType(int t) => t >= 0x01 && t <= 0x09;

/// Reassembles frames from arbitrary chunks of a BLE byte stream.
class FrameDecoder {
  final List<int> _buf = [];

  void add(List<int> chunk) => _buf.addAll(chunk);

  /// Returns every complete, valid message buffered so far; garbage and corrupt frames are skipped.
  List<StickyMessage> takeMessages() {
    final out = <StickyMessage>[];
    while (true) {
      final start = _buf.indexOf(_sync);
      if (start < 0) {
        _buf.clear();
        return out;
      }
      if (start > 0) _buf.removeRange(0, start);
      if (_buf.length < 4) return out;
      final type = _buf[1];
      final length = _buf[2] | (_buf[3] << 8);
      if (!_knownType(type) || length > maxPayload) {
        _buf.removeAt(
          0,
        ); // not a real frame start: resynchronise on the next 0xA5
        continue;
      }
      final total = 1 + 3 + length + 2;
      if (_buf.length < total) return out;
      final body = _buf.sublist(1, 4 + length);
      final crc = _buf[4 + length] | (_buf[5 + length] << 8);
      if (crc16(body) != crc) {
        _buf.removeAt(0);
        continue;
      }
      final message = _decode(
        type,
        Uint8List.fromList(_buf.sublist(4, 4 + length)),
      );
      _buf.removeRange(0, total);
      if (message != null) out.add(message);
    }
  }
}
