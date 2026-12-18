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
  Future<StickyTransport> connect() async {
    if (!await FlutterBluePlus.isSupported) {
      throw const StickyUnavailable(
        'Bluetooth is not available on this device.',
      );
    }
    if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
      throw const StickyUnavailable('Bluetooth is off.');
    }
    final device = await _scan();
    await device.connect(
      timeout: const Duration(seconds: 10),
      autoConnect: false,
    );
    try {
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
