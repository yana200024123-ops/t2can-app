import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'github.dart';
import 'ble_ota.dart';

void main() => runApp(const T2CanApp());

class T2CanApp extends StatelessWidget {
  const T2CanApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'T-2Can OTA',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF3B82F6), brightness: Brightness.dark),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _store = FlutterSecureStorage();

  final _owner = TextEditingController();
  final _repo = TextEditingController();
  final _branch = TextEditingController(text: 'main');
  final _path = TextEditingController(text: 'ota');
  final _token = TextEditingController();

  BleOta? _ble;
  bool _connected = false;
  bool _busy = false;
  int _deviceVer = -1;
  double _progress = 0;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    _owner.text = await _store.read(key: 'owner') ?? '';
    _repo.text = await _store.read(key: 'repo') ?? '';
    _branch.text = await _store.read(key: 'branch') ?? 'main';
    _path.text = await _store.read(key: 'path') ?? 'ota';
    _token.text = await _store.read(key: 'token') ?? '';
    setState(() {});
  }

  Future<void> _saveSettings() async {
    await _store.write(key: 'owner', value: _owner.text.trim());
    await _store.write(key: 'repo', value: _repo.text.trim());
    await _store.write(key: 'branch', value: _branch.text.trim());
    await _store.write(key: 'path', value: _path.text.trim());
    await _store.write(key: 'token', value: _token.text.trim());
  }

  GithubConfig get _gh => GithubConfig(
        owner: _owner.text.trim(),
        repo: _repo.text.trim(),
        branch: _branch.text.trim(),
        path: _path.text.trim(),
        token: _token.text.trim(),
      );

  void _set(String s) => setState(() => _status = s);

  // ---- Підключення до плати по BLE ----
  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      if (await FlutterBluePlus.adapterState.first !=
          BluetoothAdapterState.on) {
        _set('Увімкни Bluetooth');
        return;
      }
      _set('Шукаю плату T2Can...');
      final res = await BleOta.scan();
      if (res == null) {
        _set('Плату не знайдено. Вона поряд і ввімкнена?');
        return;
      }
      _ble = BleOta();
      await _ble!.connect(res.device);
      _deviceVer = await _ble!.readVersion();
      setState(() => _connected = true);
      _set('Підключено. Версія на платі: v$_deviceVer');
    } catch (e) {
      _set('Помилка підключення: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  // ---- Повний цикл: GitHub -> BLE ----
  Future<void> _update() async {
    if (!_gh.isComplete) {
      _set('Заповни налаштування GitHub (кнопка вгорі справа)');
      return;
    }
    if (!_connected || _ble == null) {
      _set('Спершу підключись до плати');
      return;
    }
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      _set('Перевіряю версію на GitHub...');
      final ghVer = await GithubService.fetchVersion(_gh);
      if (ghVer == _deviceVer) {
        _set('На платі вже v$_deviceVer — оновлювати нема що');
        return;
      }

      _set('Завантажую прошивку v$ghVer з GitHub...');
      final fw = await GithubService.fetchFirmware(_gh,
          onProgress: (r, t) => setState(
              () => _progress = t > 0 ? r / t * 0.3 : 0)); // 0..30% = download

      _set('Заливаю на плату по Bluetooth...');
      await _ble!.upload(fw,
          onProgress: (s, t) =>
              setState(() => _progress = 0.3 + (s / t) * 0.7)); // 30..100%

      _set('Готово! Плата оновлюється на v$ghVer і перезавантажується.');
      setState(() {
        _connected = false;
        _deviceVer = ghVer;
      });
    } catch (e) {
      _set('Помилка: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _openSettings() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => Padding(
        padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Налаштування GitHub',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _field(_owner, 'Власник (owner)', 'yana200024123-ops'),
          _field(_repo, 'Репозиторій', 't2can-ota'),
          _field(_branch, 'Гілка', 'main'),
          _field(_path, 'Тека з прошивкою', 'ota'),
          _field(_token, 'GitHub токен (Contents: Read)', '', obscure: true),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () async {
                await _saveSettings();
                if (mounted) Navigator.pop(context);
                _set('Налаштування збережено');
              },
              child: const Text('Зберегти'),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _field(TextEditingController c, String label, String hint,
      {bool obscure = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        controller: c,
        obscureText: obscure,
        decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('T-2Can OTA'),
        actions: [
          IconButton(
              onPressed: _busy ? null : _openSettings,
              icon: const Icon(Icons.settings)),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: ListTile(
                leading: Icon(
                    _connected ? Icons.bluetooth_connected : Icons.bluetooth,
                    color: _connected ? Colors.blue : null),
                title: Text(_connected
                    ? 'Плата підключена'
                    : 'Плата не підключена'),
                subtitle: Text(
                    _connected ? 'Версія на платі: v$_deviceVer' : 'T2Can (BLE)'),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _connect,
              icon: const Icon(Icons.search),
              label: Text(_connected ? 'Перепідключитись' : 'Підключити плату'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: (_busy || !_connected) ? null : _update,
              icon: const Icon(Icons.system_update),
              label: const Text('Оновити прошивку з GitHub'),
            ),
            const SizedBox(height: 24),
            if (_busy || _progress > 0)
              LinearProgressIndicator(
                  value: _progress == 0 ? null : _progress, minHeight: 8),
            const SizedBox(height: 12),
            Text(_status, style: const TextStyle(fontSize: 14)),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _ble?.dispose();
    super.dispose();
  }
}
