import 'dart:async';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// BLE-OTA клієнт для плати T-2Can.
/// Сервіс 0xFF00: FF01 data (write), FF02 ctrl (write+notify), FF03 version (read).
/// Протокол ctrl: 0x01+size[4 LE]=BEGIN, 0x02=END, 0x03=ABORT.
/// Статуси notify: 0x10 ready, 0x11 aborted, 0x12 success, 0x1F+code error.
class BleOta {
  static final Guid svcUuid = Guid('FF00');
  static final Guid dataUuid = Guid('FF01');
  static final Guid ctrlUuid = Guid('FF02');
  static final Guid verUuid = Guid('FF03');

  BluetoothDevice? device;
  BluetoothCharacteristic? _data, _ctrl, _ver;
  StreamSubscription<List<int>>? _ctrlSub;
  final _status = StreamController<int>.broadcast();

  Stream<int> get status => _status.stream;

  /// Сканує плату (за сервісом FF00 або іменем "T2Can").
  static Future<ScanResult?> scan(
      {Duration timeout = const Duration(seconds: 8)}) async {
    ScanResult? found;
    final sub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        final hasSvc = r.advertisementData.serviceUuids.contains(svcUuid);
        final isName = r.device.platformName == 'T2Can' ||
            r.advertisementData.advName == 'T2Can';
        if (hasSvc || isName) found = r;
      }
    });
    // Скануємо все й фільтруємо вручну (надійніше, ніж фільтр withServices,
    // якщо UUID їде у scan-response).
    await FlutterBluePlus.startScan(timeout: timeout);
    await FlutterBluePlus.isScanning.where((s) => s == false).first;
    await sub.cancel();
    return found;
  }

  Future<void> connect(BluetoothDevice d) async {
    device = d;
    await d.connect(timeout: const Duration(seconds: 15));
    try {
      await d.requestMtu(247); // Android; iOS узгоджує MTU сам
    } catch (_) {}
    final services = await d.discoverServices();
    final svc = services.firstWhere((s) => s.uuid == svcUuid,
        orElse: () => throw 'Сервіс FF00 не знайдено — не та прошивка?');
    for (final ch in svc.characteristics) {
      if (ch.uuid == dataUuid) _data = ch;
      if (ch.uuid == ctrlUuid) _ctrl = ch;
      if (ch.uuid == verUuid) _ver = ch;
    }
    if (_data == null || _ctrl == null) {
      throw 'Характеристики OTA не знайдено';
    }
    await _ctrl!.setNotifyValue(true);
    _ctrlSub = _ctrl!.onValueReceived.listen((v) {
      if (v.isNotEmpty) _status.add(v[0]);
    });
  }

  Future<int> readVersion() async {
    if (_ver == null) return -1;
    final v = await _ver!.read();
    return int.tryParse(String.fromCharCodes(v).trim()) ?? -1;
  }

  Future<void> _waitFor(int code,
      {Duration t = const Duration(seconds: 12)}) async {
    final c = await status.firstWhere((x) => x == code || x == 0x1F).timeout(t);
    if (c == 0x1F) throw 'Плата повернула помилку OTA';
  }

  /// Повна заливка: BEGIN -> потік чанків -> END. onProgress(sent, total).
  Future<void> upload(List<int> firmware,
      {void Function(int sent, int total)? onProgress}) async {
    final total = firmware.length;

    // BEGIN + розмір (little-endian)
    final begin = <int>[
      0x01,
      total & 0xFF,
      (total >> 8) & 0xFF,
      (total >> 16) & 0xFF,
      (total >> 24) & 0xFF,
    ];
    final ready = _waitFor(0x10);
    await _ctrl!.write(begin, withoutResponse: false);
    await ready;

    // Потік чанків (write-with-response = природний контроль потоку)
    final mtu = device?.mtuNow ?? 23;
    final chunk = (mtu - 3).clamp(20, 512);
    int sent = 0;
    while (sent < total) {
      final end = (sent + chunk > total) ? total : sent + chunk;
      await _data!.write(firmware.sublist(sent, end), withoutResponse: false);
      sent = end;
      onProgress?.call(sent, total);
    }

    // END -> плата перевіряє й перезавантажується
    final done = _waitFor(0x12, t: const Duration(seconds: 25));
    await _ctrl!.write([0x02], withoutResponse: false);
    await done;
  }

  Future<void> dispose() async {
    await _ctrlSub?.cancel();
    try {
      await device?.disconnect();
    } catch (_) {}
    await _status.close();
  }
}
