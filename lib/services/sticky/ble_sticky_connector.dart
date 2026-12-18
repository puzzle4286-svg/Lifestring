import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'sticky_protocol.dart';
import 'sticky_transport.dart';

final _service = Guid('9e2b0001-6c1d-4a7b-8f35-0a1d5e7c2b44');
final _rx = Guid('9e2b0002-6c1d-4a7b-8f35-0a1d5e7c2b44'); // phone -> Sticky
final _tx = Guid('9e2b0003-6c1d-4a7b-8f35-0a1d5e7c2b44'); // Sticky -> phone

/// Talks to a Sticky over BLE with flutter_blue_plus (Android).
class BleStickyConnector implements StickyConnector {
  const BleStickyConnector({this.scanTimeout = const Duration(seconds: 12)});

  final Duration scanTimeout;

  @override
  Future<StickyTransport> connect({bool interactive = true}) async {
    if (!await FlutterBluePlus.isSupported) {
      throw const StickyUnavailable(
        'Bluetooth is not available on this device.',
      );
    }
    if (!await _bluetoothOn()) {
      throw const StickyUnavailable('Bluetooth is off.');
    }
    final device = await _scan();
    await device.connect(
      timeout: const Duration(seconds: 10),
      autoConnect: false,
    );
    try {
      await _ensureBonded(device, interactive);
      await device.requestMtu(247);
      final services = await device.discoverServices();
      final service = services.where((s) => s.uuid == _service).firstOrNull;
      final rx = service?.characteristics
          .where((c) => c.uuid == _rx)
          .firstOrNull;
      final tx = service?.characteristics
          .where((c) => c.uuid == _tx)
          .firstOrNull;
      if (rx == null || tx == null) {
        throw const StickyUnavailable(
          'Device found, but it is not a Sticky running StickySync.',
        );
      }
      final transport = _BleTransport(device, rx, tx);
      await transport._start();
      return transport;
    } catch (_) {
      await device.disconnect();
      rethrow;
    }
  }

  /// The Sticky only talks to a bonded phone. The first time, Android asks for the 6-digit code shown on the
  /// Sticky's screen (press OK on the Sticky first if it already has another phone).
  Future<void> _ensureBonded(BluetoothDevice device, bool interactive) async {
    if (await device.bondState.first == BluetoothBondState.bonded) return;
    if (!interactive) {
      throw const StickyUnavailable('Not paired yet: sync once from Settings.');
    }
    try {
      await device.createBond(timeout: 90);
    } catch (_) {
      throw const StickyUnavailable(
        'Pairing failed. Press OK on the Sticky, then sync again and type the code it shows.',
      );
    }
    if (await device.bondState.first != BluetoothBondState.bonded) {
      throw const StickyUnavailable('Pairing was not completed.');
    }
  }

  /// The adapter state is "unknown" for a moment after the app starts; wait for the real one.
  Future<bool> _bluetoothOn() async {
    try {
      final state = await FlutterBluePlus.adapterState
          .firstWhere((s) => s != BluetoothAdapterState.unknown)
          .timeout(const Duration(seconds: 3));
      return state == BluetoothAdapterState.on;
    } on TimeoutException {
      return false;
    }
  }

  @override
  Future<bool?> peek() async {
    if (!await FlutterBluePlus.isSupported || !await _bluetoothOn()) {
      return null;
    }
    final seen = Completer<bool>();
    final sub = FlutterBluePlus.onScanResults.listen((results) {
      if (results.isEmpty || seen.isCompleted) return;
      final data = results.last.advertisementData.manufacturerData[0xFFFF];
      // Firmware without the flag counts as "has changes": better one needless sync than a missed one.
      seen.complete(data == null || data.isEmpty || data.first != 0);
    });
    try {
      await FlutterBluePlus.startScan(
        withServices: [_service],
        timeout: const Duration(seconds: 5),
      );
      return await seen.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw TimeoutException('no Sticky'),
      );
    } on TimeoutException {
      return null;
    } finally {
      await sub.cancel();
      await FlutterBluePlus.stopScan();
    }
  }

  Future<BluetoothDevice> _scan() async {
    final found = Completer<BluetoothDevice>();
    final sub = FlutterBluePlus.onScanResults.listen((results) {
      if (results.isNotEmpty && !found.isCompleted) {
        found.complete(results.last.device);
      }
    });
    try {
      await FlutterBluePlus.startScan(
        withServices: [_service],
        timeout: scanTimeout,
      );
      return await found.future.timeout(
        scanTimeout,
        onTimeout: () => throw const StickyUnavailable(
          'No Sticky found nearby. Is it awake and in range?',
        ),
      );
    } finally {
      await sub.cancel();
      await FlutterBluePlus.stopScan();
    }
  }
}

class _BleTransport implements StickyTransport {
  _BleTransport(this._device, this._rx, this._tx);

  final BluetoothDevice _device;
  final BluetoothCharacteristic _rx;
  final BluetoothCharacteristic _tx;
  final _decoder = FrameDecoder();
  final _out = StreamController<StickyMessage>.broadcast();
  StreamSubscription<List<int>>? _values;
  StreamSubscription<BluetoothConnectionState>? _state;

  Future<void> _start() async {
    _values = _tx.onValueReceived.listen((bytes) {
      _decoder.add(bytes);
      for (final m in _decoder.takeMessages()) {
        _out.add(m);
      }
    });
    _state = _device.connectionState.listen((s) {
      if (s == BluetoothConnectionState.disconnected && !_out.isClosed) {
        _out.close();
      }
    });
    await _tx.setNotifyValue(true);
  }

  @override
  Stream<StickyMessage> get messages => _out.stream;

  @override
  Future<void> send(StickyMessage message) async {
    final bytes = encodeFrame(message);
    final chunk = (_device.mtuNow - 3).clamp(20, 244);
    for (var i = 0; i < bytes.length; i += chunk) {
      final end = i + chunk < bytes.length ? i + chunk : bytes.length;
      await _rx.write(
        bytes.sublist(i, end),
        withoutResponse: true,
        allowLongWrite: false,
      );
    }
  }

  @override
  Future<void> close() async {
    await _values?.cancel();
    await _state?.cancel();
    if (!_out.isClosed) await _out.close();
    await _device.disconnect();
  }
}
