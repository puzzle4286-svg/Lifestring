# Sticky sync protocol, version 1

Wire format between Lifestring (BLE central) and the reTerminal Sticky firmware (BLE peripheral).
The firmware repo (StickySync) implements the same bytes; the Dart tests in
`test/services/sticky/sticky_protocol_test.dart` hold the golden vectors both sides must match.

All integers are little-endian. Text is UTF-8, never NUL-terminated.

## Frame

```
0xA5 | type u8 | length u16 | payload[length] | crc16 u16
```

`crc16` is CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF, no reflection; check value of "123456789" is 0x29B1)
over `type`, `length` and `payload`. A receiver scans for 0xA5, and on a bad CRC drops that sync byte and rescans.
Frames may be split across BLE writes/notifications at any byte; a receiver buffers until a frame is complete.
Maximum payload: 480 bytes.

## Messages

| Type | Name | Direction | Payload |
|---|---|---|---|
| 0x01 | HELLO | phone -> Sticky | `utc u32` (unix s), `tzMinutes i16`, `lastAckedSeq u32` |
| 0x02 | EVENT | Sticky -> phone | `seq u32`, `ts u32` (unix s, 0 = clock untrusted), `kind u8`, `flag u8`, `key u32` |
| 0x03 | EVENTS_DONE | Sticky -> phone | `lastSeq u32`, `count u16` |
| 0x04 | ACK | phone -> Sticky | `seq u32` (highest event seq applied) |
| 0x05 | STATE_BEGIN | phone -> Sticky | `activeActivityId u32`, `activityCount u8`, `year u16`, `month u8`, `day u8` (date of the note the goals come from), `itemCount u16` |
| 0x06 | STATE_ACTIVITY | phone -> Sticky | `index u8` (grid slot 0..7), `id u32`, `name` (rest) |
| 0x07 | STATE_ITEM | phone -> Sticky | `key u32`, `done u8`, `text` (rest) |
| 0x08 | STATE_END | phone -> Sticky | empty |
| 0x09 | STATE_ICON | phone -> Sticky | `index u8` (grid slot, as STATE_ACTIVITY), `w u8`, `h u8`, bitmap: rows top to bottom, `(w+7)/8` bytes each, MSB first, 1 = ink |

EVENT `kind`: 1 = checkbox (`key` = goal key, `flag` = done 0/1), 2 = activity switch (`key` = Lifestring activity id).
Goal key: FNV-1a 32 of `sourceDate + "\n" + text` with whitespace collapsed (see `goalKey`).

## Session

1. Phone connects and sends HELLO. The Sticky sets its clock and answers with every EVENT after `lastAckedSeq`,
   then EVENTS_DONE.
2. The phone applies the events, sends ACK, then STATE_BEGIN, STATE_ACTIVITY x n, STATE_ITEM x m, STATE_END.
   The Sticky replaces its state atomically on STATE_END (a session that breaks off leaves the old state).
3. Either side may disconnect after STATE_END.

## Activity icons
The phone draws each activity's icon with Flutter (the same glyph as its grid tile), thresholds it at 50 % opacity and
sends it as STATE_ICON after that slot's STATE_ACTIVITY: 40 x 40 px, 200 bytes. The Sticky only accepts 40 x 40.
A tile with a bitmap shows just the icon, centred (white on the active tile); a tile without one shows the first
letter of the name, as the phone does. STATE_BEGIN clears all bitmaps, so removing an icon on the phone removes it
on the Sticky at the next sync. Old firmware ignores the unknown message type.

## Event storage and overflow
- The Sticky keeps events in a 64 KiB flash ring (4096 records, `eventlog.cpp` in StickySync). They survive reboots
  and power loss.
- After a session completes (the state is replaced, so it includes everything acknowledged), the Sticky erases the
  flash sectors (256 events each) whose events are all acknowledged. The sector holding the newest event stays, so
  `seq` keeps counting across reboots. Unacknowledged events are never erased. At most two sectors are erased per
  session (the radio stays responsive), and nothing is erased while more than one phone is paired, since the
  other phone may still need the events. History is not kept as a backup: a reinstalled app starts from what
  the Sticky has not yet delivered.
- Only if more than ~4000 events pile up without a sync does the ring wrap and overwrite the oldest unsynced ones.
- `seq` has no holes, so the phone detects loss: if the first event it receives has `seq > lastAckedSeq + 1`, the
  events in between were overwritten before a sync. It applies the rest and reports "N older events lost".
- If the Sticky's log was reset (`lastAckedSeq` above its newest `seq`), it resends everything.

## Pairing and presence (added 2026-12-19)
- The RX characteristic needs an authenticated (bonded, passkey) link. The Sticky displays a 6-digit passkey; the
  phone calls `createBond` before the first session. Further phones can pair only while the Sticky's pairing window
  (OK button, 2 min) is open.
- The Sticky advertises only inside a 1-minute sync window opened by its OK button (radio otherwise off). A first phone
  pairs in that window; with a phone already bonded, holding OK for 2 s opens the window with pairing allowed. A short OK press while the
  window is open closes it.
  Advertising data carries manufacturer data `FF FF <dirty>` (company id 0xFFFF, test/unassigned): `dirty` is 1
  when the Sticky has events the phone has not acknowledged (informational; the phone no longer peeks). Scan filter:
  service UUID. The window closes when the phone disconnects after a completed session, or after 1 minute.
- State frames may announce more than 64 items; the Sticky keeps the first 64 and shows "+N more goals".
