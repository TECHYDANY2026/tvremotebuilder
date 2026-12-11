import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:androidtv_direct/androidtv_direct.dart';

late SharedPreferences prefs;
const _n = MethodChannel('tvr/native');
Future<T?> nat<T>(String m, [dynamic a]) async {
  try {
    return await _n.invokeMethod<T>(m, a);
  } catch (_) {
    return null;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  prefs = await SharedPreferences.getInstance();
  final tv = Platform.isAndroid && (await nat<bool>('isTv') ?? false);
  runApp(MaterialApp(
    title: 'TV Remote',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: tv ? const ReceiverPage() : const HomePage(),
  ));
}

void toast(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

// Keys used everywhere: up down left right ok home back voice
abstract class Conn {
  Future<void> key(String k);
  Future<void> open(Map<String, String> shortcut);
  Future<void> close();
  Future<void> text(String t);
  Future<bool> fieldActive() async => false;
  void resetText() {}
}

// ---- Method 1: Wi-Fi pairing code (Android TV / Google TV) ----
class WifiConn extends Conn {
  final TvRemote r;
  WifiConn(this.r);
  static final _m = {
    'up': TvKey.dpadUp,
    'down': TvKey.dpadDown,
    'left': TvKey.dpadLeft,
    'right': TvKey.dpadRight,
    'ok': TvKey.dpadCenter,
    'home': TvKey.home,
    'back': TvKey.back,
    'voice': TvKey.assist, // VERIFY name if build fails
    'volup': TvKey.volumeUp,
    'voldown': TvKey.volumeDown,
    'mute': TvKey.volumeMute, // VERIFY name if build fails
  };
  @override
  Future<void> key(String k) async => r.press(_m[k]!);
  @override
  Future<void> open(Map<String, String> s) async {
    if ((s['url'] ?? '').isEmpty) {
      throw Exception('This shortcut needs the "App on TV" connection');
    }
    r.openLink(s['url']!);
  }

  @override
  Future<void> close() => r.close();
  @override
  Future<bool> fieldActive() async => r.textField != null;
  @override
  Future<void> text(String t) async {
    final f = r.textField;
    if (f == null) throw Exception('Select a search box on the TV first');
    await f.setText(t);
  }
}

// ---- Method 2: Bluetooth (phone acts as a Bluetooth keyboard/remote) ----
class BtConn extends Conn {
  @override
  Future<void> key(String k) async => nat<bool>('hidKey', k);
  @override
  Future<void> open(Map<String, String> s) async {
    final m = s['macro'] ?? '';
    if (m.isEmpty) throw Exception('This shortcut has no Bluetooth key sequence');
    for (final k in m.split(',')) {
      await key(k);
      await Future.delayed(const Duration(milliseconds: 700));
    }
  }
  @override
  Future<void> close() async {}
  String _last = '';
  Future<void> _q = Future.value();
  @override
  void resetText() => _last = '';
  @override
  Future<void> text(String t) {
    _q = _q.then((_) async {
      var p = 0;
      while (p < _last.length && p < t.length && _last[p] == t[p]) {
        p++;
      }
      for (var i = _last.length; i > p; i--) {
        await nat('hidKey', 'bksp');
        await Future.delayed(const Duration(milliseconds: 20));
      }
      for (final ch in t.substring(p).split('')) {
        await nat('hidChar', ch);
        await Future.delayed(const Duration(milliseconds: 20));
      }
      _last = t;
    });
    return _q;
  }
}

// ---- Method 3: this app on the TV + this app on the phone ----
class LinkConn extends Conn {
  final WebSocket ws;
  final Stream bc;
  LinkConn(this.ws, this.bc);
  @override
  Future<void> key(String k) async => ws.add(jsonEncode({'t': 'key', 'k': k}));
  @override
  Future<void> open(Map<String, String> s) async =>
      ws.add(jsonEncode({'t': 'launch', 'pkg': s['pkg'], 'url': s['url']}));
  Future<List<Map<String, String>>> apps() async {
    ws.add(jsonEncode({'t': 'apps'}));
    final m = await bc
        .firstWhere((e) => e is String && jsonDecode(e).containsKey('apps'))
        .timeout(const Duration(seconds: 10));
    return (jsonDecode(m)['apps'] as List)
        .map((e) => Map<String, String>.from(e))
        .toList();
  }

  @override
  Future<void> close() => ws.close();
  @override
  Future<void> text(String t) async => ws.add(jsonEncode({'t': 'text', 'v': t}));
  @override
  Future<bool> fieldActive() async {
    ws.add(jsonEncode({'t': 'field'}));
    try {
      final m = await bc
          .firstWhere((e) => e is String && jsonDecode(e).containsKey('field'))
          .timeout(const Duration(seconds: 2));
      return jsonDecode(m)['field'] == true;
    } catch (_) {
      return false;
    }
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});
  @override
  Widget build(BuildContext c) {
    Widget tile(IconData i, String t, String sub, Widget page) => Card(
          child: ListTile(
            leading: Icon(i, size: 30),
            title: Text(t),
            subtitle: Text(sub),
            onTap: () =>
                Navigator.push(c, MaterialPageRoute(builder: (_) => page)),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('How do you want to connect?')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            tile(Icons.wifi, 'Wi-Fi pairing code',
                'Android TV / Google TV. Code appears on the TV.',
                const ConnectPage(link: false)),
            if (Platform.isAndroid)
              tile(Icons.bluetooth, 'Bluetooth',
                  'Phone acts as a Bluetooth remote. Any TV with Bluetooth input.',
                  const BluetoothPage()),
            tile(Icons.tv, 'App on TV',
                'Install this app on the TV too (Android TV). Code appears on the TV.',
                const ConnectPage(link: true)),
            if (Platform.isAndroid)
              tile(Icons.settings_remote, 'Use this device as the TV',
                  'Receiver mode for the "App on TV" method.',
                  const ReceiverPage()),
          ]),
        ),
      ),
    );
  }
}

Future<String?> askCode(BuildContext c, {int len = 6}) => showDialog<String>(
      context: c,
      barrierDismissible: false,
      builder: (d) {
        final t = TextEditingController();
        return AlertDialog(
          title: const Text('Enter the code shown on your TV'),
          content: TextField(
              controller: t,
              autofocus: true,
              maxLength: len,
              textCapitalization: TextCapitalization.characters),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(d, t.text.trim()),
                child: const Text('OK')),
          ],
        );
      },
    );

class ConnectPage extends StatefulWidget {
  final bool link;
  const ConnectPage({super.key, required this.link});
  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  late final _ip =
      TextEditingController(text: prefs.getString(widget.link ? 'lip' : 'ip'));
  bool _busy = false;

  Future<TvClientIdentity> _identity() async {
    final pem = prefs.getString('identity');
    if (pem != null) return TvClientIdentity.fromPem(pem);
    final id = await TvClientIdentity.generate(now: DateTime.now());
    await prefs.setString('identity', id.toPem());
    return id;
  }

  Future<Conn?> _wifi(String ip) async {
    final id = await _identity();
    String? fp = prefs.getString('fp_$ip');
    if (fp == null) {
      final pairing =
          await TvPairing.start(ip, identity: id, clientName: 'TV Remote');
      dynamic paired;
      while (paired == null) {
        final code = await askCode(context);
        if (code == null || code.isEmpty) return null;
        try {
          paired = await pairing.finish(code);
        } catch (_) {
          if (mounted) toast(context, 'Wrong code, try again');
        }
      }
      fp = paired.fingerprint as String;
      await prefs.setString('fp_$ip', fp);
    }
    return WifiConn(await TvRemote.connect(ip,
        identity: id,
        fingerprint: fp,
        features: {...TvFeature.defaults, TvFeature.ime}));
  }

  Future<Conn?> _link(String ip) async {
    final code = await askCode(context);
    if (code == null || code.isEmpty) return null;
    final ws = await WebSocket.connect('ws://$ip:8765')
        .timeout(const Duration(seconds: 8));
    final bc = ws.asBroadcastStream();
    ws.add(jsonEncode({'code': code}));
    final ok = jsonDecode(await bc.first.timeout(const Duration(seconds: 8)));
    if (ok['ok'] != true) {
      await ws.close();
      throw Exception('Wrong code');
    }
    return LinkConn(ws, bc);
  }

  Future<void> _go() async {
    final ip = _ip.text.trim();
    if (ip.isEmpty) return toast(context, 'Enter the TV IP address');
    setState(() => _busy = true);
    try {
      final c = widget.link ? await _link(ip) : await _wifi(ip);
      if (c != null) {
        await prefs.setString(widget.link ? 'lip' : 'ip', ip);
        if (mounted) {
          Navigator.pushReplacement(context,
              MaterialPageRoute(builder: (_) => RemotePage(conn: c)));
        }
      }
    } catch (e) {
      if (mounted) toast(context, 'Connection failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(
            title: Text(widget.link ? 'App on TV' : 'Wi-Fi pairing code')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                  controller: _ip,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'TV IP address (e.g. 192.168.1.30)',
                      border: OutlineInputBorder()),
                ),
                const SizedBox(height: 16),
                FilledButton(
                    onPressed: _busy ? null : _go,
                    child: Text(_busy ? 'Connecting…' : 'Connect')),
                const SizedBox(height: 12),
                Text(
                    widget.link
                        ? 'Open this app on the TV. It shows its IP address and a code.'
                        : 'A pairing code will appear on your TV. Enter it here.',
                    textAlign: TextAlign.center),
              ]),
            ),
          ),
        ),
      );
}

class BluetoothPage extends StatefulWidget {
  const BluetoothPage({super.key});
  @override
  State<BluetoothPage> createState() => _BluetoothPageState();
}

class _BluetoothPageState extends State<BluetoothPage> {
  List<Map> _devs = [];
  bool _ready = false;
  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final ok = await nat<bool>('hidStart') ?? false;
    final d = await nat<List>('hidDevices') ?? [];
    setState(() {
      _ready = ok;
      _devs = d.map((e) => Map.from(e)).toList();
    });
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(title: const Text('Bluetooth'), actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _init)
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text(
              '1. On the TV open Settings > Remotes & Accessories > Add accessory.\n'
              '2. On this phone choose the TV below. If it is missing, pair the phone with the TV in Android Bluetooth settings first.\n'
              '3. Allow the Bluetooth permission if asked, then tap refresh.'),
          if (!_ready)
            const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Bluetooth remote is not ready (needs Android 9+ and permission). Tap refresh.')),
          for (final d in _devs)
            ListTile(
              leading: const Icon(Icons.tv),
              title: Text('${d['name']}'),
              subtitle: Text('${d['address']}'),
              onTap: () async {
                await nat<bool>('hidConnect', d['address']);
                if (!c.mounted) return;
                Navigator.pushReplacement(c,
                    MaterialPageRoute(builder: (_) => RemotePage(conn: BtConn())));
              },
            ),
        ]),
      );
}

// ---- Receiver (runs on the TV) ----
class ReceiverPage extends StatefulWidget {
  const ReceiverPage({super.key});
  @override
  State<ReceiverPage> createState() => _ReceiverPageState();
}

class _ReceiverPageState extends State<ReceiverPage> {
  HttpServer? _s;
  String _code = '', _ip = '…';
  int _fails = 0;
  bool _a11y = false;
  Timer? _t;

  String _newCode() => (Random.secure().nextInt(900000) + 100000).toString();

  @override
  void initState() {
    super.initState();
    _code = _newCode();
    _start();
    _t = Timer.periodic(const Duration(seconds: 2), (_) async {
      final a = await nat<bool>('a11yOn') ?? false;
      if (mounted && a != _a11y) setState(() => _a11y = a);
    });
  }

  Future<void> _start() async {
    final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final i in ifs) {
      for (final a in i.addresses) {
        if (!a.isLoopback) _ip = a.address;
      }
    }
    _s = await HttpServer.bind(InternetAddress.anyIPv4, 8765);
    setState(() {});
    _s!.listen((req) async {
      if (!WebSocketTransformer.isUpgradeRequest(req)) {
        req.response.statusCode = 404;
        return req.response.close();
      }
      final ws = await WebSocketTransformer.upgrade(req);
      var authed = false;
      ws.listen((m) async {
        final j = jsonDecode(m as String);
        if (!authed) {
          if (j['code'] == _code) {
            authed = true;
            ws.add(jsonEncode({'ok': true}));
          } else {
            ws.add(jsonEncode({'ok': false}));
            ws.close();
            if (++_fails >= 5) {
              _fails = 0;
              setState(() => _code = _newCode());
            }
          }
          return;
        }
        switch (j['t']) {
          case 'key':
            final k = j['k'] as String;
            if (k == 'volup' || k == 'voldown' || k == 'mute') {
              await nat('volume', k);
            } else {
              await nat('a11yKey', k);
            }
          case 'text':
            await nat('setText', j['v']);
          case 'field':
            ws.add(jsonEncode({'field': await nat<bool>('hasField') ?? false}));
          case 'launch':
            await nat('launch', {'pkg': j['pkg'], 'url': j['url']});
          case 'apps':
            ws.add(jsonEncode({'apps': await nat<List>('apps') ?? []}));
        }
      });
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    _s?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('TV Remote receiver', style: TextStyle(fontSize: 22)),
            const SizedBox(height: 24),
            Text('IP: $_ip', style: const TextStyle(fontSize: 28)),
            const SizedBox(height: 12),
            Text('CODE: $_code',
                style: const TextStyle(fontSize: 48, letterSpacing: 6)),
            const SizedBox(height: 24),
            if (!_a11y) ...[
              const Text('Turn on "TV Remote" accessibility service so the phone can control the TV.'),
              const SizedBox(height: 8),
              FilledButton(
                  onPressed: () => nat('a11yOpen'),
                  child: const Text('Open accessibility settings')),
            ] else
              const Text('Ready. Enter the IP and code on your phone.'),
          ]),
        ),
      );
}

// ---- The remote ----
class RemotePage extends StatefulWidget {
  final Conn conn;
  const RemotePage({super.key, required this.conn});
  @override
  State<RemotePage> createState() => _RemotePageState();
}

const knownApps = {
  'YouTube': 'https://www.youtube.com',
  'Netflix': 'https://www.netflix.com',
  'Prime Video': 'https://app.primevideo.com',
  'JioHotstar': 'https://www.hotstar.com',
  'Spotify': 'https://open.spotify.com',
  'Disney+': 'https://www.disneyplus.com',
};

class _RemotePageState extends State<RemotePage> {
  late List<Map<String, String>> sc = [
    for (final e in jsonDecode(prefs.getString('shortcuts') ?? '[]') as List)
      Map<String, String>.from(e)
  ];
  void _save() => prefs.setString('shortcuts', jsonEncode(sc));

  final _ctl = TextEditingController();
  final _focus = FocusNode();
  Timer? _poll;
  bool _active = false;

  @override
  void initState() {
    super.initState();
    // When a search box gets selected on the TV, pop up the phone keyboard.
    _poll = Timer.periodic(const Duration(milliseconds: 900), (_) async {
      var a = false;
      try {
        a = await widget.conn.fieldActive();
      } catch (_) {}
      if (!mounted) return;
      if (a && !_active) {
        _ctl.clear();
        widget.conn.resetText();
        _focus.requestFocus();
      }
      _active = a;
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) toast(context, '$e'.replaceFirst('Exception: ', ''));
    }
  }

  Future<Map<String, String>?> _macroDialog() {
    final name = TextEditingController();
    final keys = <String>['home'];
    return showDialog<Map<String, String>>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Shortcut key sequence'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'App name')),
              const SizedBox(height: 8),
              Text(keys.join(' > ')),
              Wrap(spacing: 4, children: [
                for (final k in ['up', 'down', 'left', 'right', 'ok', 'back', 'home'])
                  ActionChip(label: Text(k), onPressed: () => set(() => keys.add(k)))
              ]),
              TextButton(
                  onPressed: () => set(() => keys
                    ..clear()
                    ..add('home')),
                  child: const Text('Reset')),
              const Text(
                  'Keys are sent one by one, like pressing the remote. Example: home, right, right, ok.',
                  style: TextStyle(fontSize: 11)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty) return;
                Navigator.pop(d, {'name': name.text.trim(), 'macro': keys.join(',')});
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _add() async {
    if (sc.length >= 5) return toast(context, 'Maximum 5 shortcuts');
    if (widget.conn is BtConn) {
      final m = await _macroDialog();
      if (m != null) {
        sc.add({'name': m['name']!, 'url': '', 'pkg': '', 'macro': m['macro']!});
        _save();
        setState(() {});
      }
      return;
    }
    List<Map<String, String>> opts;
    if (widget.conn is LinkConn) {
      try {
        opts = await (widget.conn as LinkConn).apps();
      } catch (_) {
        return toast(context, 'Could not read apps from the TV');
      }
    } else {
      opts = [
        for (final e in knownApps.entries)
          {'name': e.key, 'url': e.value, 'pkg': ''}
      ];
    }
    if (!mounted) return;
    final pick = await showDialog<Map<String, String>>(
      context: context,
      builder: (d) => SimpleDialog(
        title: const Text('Add shortcut'),
        children: [
          SizedBox(
            width: 320,
            height: 360,
            child: ListView(children: [
              for (final o in opts)
                ListTile(title: Text(o['name']!), onTap: () => Navigator.pop(d, o)),
            ]),
          ),
        ],
      ),
    );
    if (pick != null) {
      sc.add({'name': pick['name']!, 'url': pick['url'] ?? '', 'pkg': pick['pkg'] ?? '', 'macro': ''});
      _save();
      setState(() {});
    }
  }

  Widget _b(IconData i, String k, {double s = 64}) => Padding(
        padding: const EdgeInsets.all(6),
        child: SizedBox(
          width: s,
          height: s,
          child: FilledButton.tonal(
            style: FilledButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => _run(() => widget.conn.key(k)),
            child: Icon(i, size: s * 0.45),
          ),
        ),
      );

  @override
  Widget build(BuildContext c) => Scaffold(
        appBar: AppBar(title: const Text('TV Remote'), actions: [
          IconButton(
            icon: const Icon(Icons.link_off),
            onPressed: () async {
              await widget.conn.close();
              if (c.mounted) {
                Navigator.pushReplacement(c,
                    MaterialPageRoute(builder: (_) => const HomePage()));
              }
            },
          ),
        ]),
        body: Center(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _b(Icons.keyboard_arrow_up, 'up'),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _b(Icons.keyboard_arrow_left, 'left'),
                _b(Icons.circle, 'ok', s: 80),
                _b(Icons.keyboard_arrow_right, 'right'),
              ]),
              _b(Icons.keyboard_arrow_down, 'down'),
              const SizedBox(height: 20),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _b(Icons.arrow_back, 'back'),
                _b(Icons.home, 'home'),
                _b(Icons.mic, 'voice'),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _b(Icons.volume_down, 'voldown'),
                _b(Icons.volume_off, 'mute'),
                _b(Icons.volume_up, 'volup'),
              ]),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                child: SizedBox(
                  width: 320,
                  child: TextField(
                    controller: _ctl,
                    focusNode: _focus,
                    decoration: const InputDecoration(
                        labelText: 'Type on TV',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.keyboard)),
                    onChanged: (v) => _run(() => widget.conn.text(v)),
                    onSubmitted: (_) => _run(() => widget.conn.key('ok')),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Wrap(spacing: 8, children: [
                for (var i = 0; i < sc.length; i++)
                  GestureDetector(
                    onLongPress: () {
                      sc.removeAt(i);
                      _save();
                      setState(() {});
                    },
                    child: ActionChip(
                        label: Text(sc[i]['name']!),
                        onPressed: () => _run(() => widget.conn.open(sc[i]))),
                  ),
                ActionChip(
                    avatar: const Icon(Icons.add),
                    label: const Text('Add shortcut'),
                    onPressed: _add),
              ]),
              const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Long-press a shortcut to remove it',
                      style: TextStyle(fontSize: 11))),
            ]),
          ),
        ),
      );
}
