import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const SareeApp());
}

/// Largest single file the receive server accepts (4 GiB).
const int _maxUploadBytes = 4 * 1024 * 1024 * 1024;

/// Largest text/link payload accepted by POST /text (64 KiB).
const int _maxTextBytes = 64 * 1024;

/// Turns a sender-supplied file name into a safe local file name.
/// Falls back to a generated name when nothing usable remains
/// (empty, whitespace-only, or dot-only names).
String _safeReceivedFileName(String rawName) {
  var safe = Uri.decodeComponent(rawName)
      .replaceAll(RegExp(r'[/\\]'), '_')
      .replaceAll(RegExp(r'[\x00-\x1f]'), '_')
      .replaceAll('..', '_')
      .trim()
      .replaceAll(RegExp(r'^\.+'), '')
      .trim();
  if (safe.isEmpty) {
    safe = 'file_${DateTime.now().millisecondsSinceEpoch}';
  }
  return safe;
}

/// Reserves a file in [dir] for [fileName] without overwriting an
/// existing file: "name.ext", then "name (1).ext", "name (2).ext", ...
/// The file is created exclusively so concurrent uploads with the
/// same name cannot pick the same path.
Future<File> _reserveUniqueReceivedFile(Directory dir, String fileName) async {
  final dot = fileName.lastIndexOf('.');
  final hasExtension = dot > 0 && dot < fileName.length - 1;
  final base = hasExtension ? fileName.substring(0, dot) : fileName;
  final extension = hasExtension ? fileName.substring(dot) : '';
  var candidate = File('${dir.path}/$fileName');
  var suffix = 1;
  while (true) {
    try {
      await candidate.create(exclusive: true);
      return candidate;
    } on FileSystemException {
      if (!await candidate.exists()) rethrow;
      candidate = File('${dir.path}/$base ($suffix)$extension');
      suffix++;
    }
  }
}

class SareeApp extends StatefulWidget {
  const SareeApp({super.key});

  @override
  State<SareeApp> createState() => _SareeAppState();
}

class _SareeAppState extends State<SareeApp> {
  ThemeMode _themeMode = ThemeMode.dark;
  Locale _locale = const Locale('ar');

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final isLight = prefs.getBool('saree_light_theme') ?? false;
    final isEn = prefs.getBool('saree_lang_en') ?? false;
    if (mounted) {
      setState(() {
        _themeMode = isLight ? ThemeMode.light : ThemeMode.dark;
        _locale = Locale(isEn ? 'en' : 'ar');
      });
    }
  }

  Future<void> _toggleTheme() async {
    final nextLight = _themeMode == ThemeMode.dark;
    setState(() => _themeMode = nextLight ? ThemeMode.light : ThemeMode.dark);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saree_light_theme', nextLight);
  }

  Future<void> _toggleLocale() async {
    final nextEn = _locale.languageCode == 'ar';
    setState(() => _locale = Locale(nextEn ? 'en' : 'ar'));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saree_lang_en', nextEn);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'سريع | Saree',
      debugShowCheckedModeBanner: false,
      locale: _locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode: _themeMode,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF1F5F9),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2563EB),
          brightness: Brightness.light,
        ),
        cardTheme: CardThemeData(
          color: Colors.white.withValues(alpha: 0.78),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.65), width: 1.2),
          ),
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF070B18),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3B82F6),
          brightness: Brightness.dark,
          surface: const Color(0xFF131D36),
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF16223F).withValues(alpha: 0.68),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.14), width: 1.1),
          ),
        ),
      ),
      home: HomePage(
        isDark: _themeMode == ThemeMode.dark,
        isArabic: _locale.languageCode == 'ar',
        onToggleTheme: _toggleTheme,
        onToggleLocale: _toggleLocale,
      ),
    );
  }
}

class InstalledApp {
  final String name;
  final String packageName;
  final String apkPath;
  final int sizeBytes;
  final Uint8List? iconBytes;

  InstalledApp({
    required this.name,
    required this.packageName,
    required this.apkPath,
    required this.sizeBytes,
    this.iconBytes,
  });

  factory InstalledApp.fromMap(Map<dynamic, dynamic> map) {
    final rawIcon = map['iconBytes'];
    return InstalledApp(
      name: map['name']?.toString() ?? 'تطبيق',
      packageName: map['packageName']?.toString() ?? '',
      apkPath: map['apkPath']?.toString() ?? '',
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      iconBytes: rawIcon is Uint8List ? rawIcon : null,
    );
  }

  String get sizeLabel =>
      '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class QueuedFile {
  final String name;
  final String path;
  final int sizeBytes;

  QueuedFile({required this.name, required this.path, required this.sizeBytes});

  String get sizeLabel {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class TransferRecord {
  final String name;
  final String sizeLabel;
  final bool isSent;
  final String peer;
  final String timeLabel;
  final String filePath;

  TransferRecord({
    required this.name,
    required this.sizeLabel,
    required this.isSent,
    required this.peer,
    required this.timeLabel,
    this.filePath = '',
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'sizeLabel': sizeLabel,
        'isSent': isSent,
        'peer': peer,
        'timeLabel': timeLabel,
        'filePath': filePath,
      };

  factory TransferRecord.fromJson(Map<String, dynamic> json) => TransferRecord(
        name: json['name']?.toString() ?? '',
        sizeLabel: json['sizeLabel']?.toString() ?? '',
        isSent: json['isSent'] == true,
        peer: json['peer']?.toString() ?? '',
        timeLabel: json['timeLabel']?.toString() ?? '',
        filePath: json['filePath']?.toString() ?? '',
      );
}

class HomePage extends StatefulWidget {
  final bool isDark;
  final bool isArabic;
  final VoidCallback onToggleTheme;
  final VoidCallback onToggleLocale;

  const HomePage({
    super.key,
    required this.isDark,
    required this.isArabic,
    required this.onToggleTheme,
    required this.onToggleLocale,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  static const _apkChannel = MethodChannel('com.saree.share/apk');

  String _t(String ar, String en) => widget.isArabic ? ar : en;

  Future<void> _checkForUpdates() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(Uri.parse(
          'https://api.github.com/repos/kemyares/saree-share/releases/latest'));
      req.headers.set('User-Agent', 'saree-share-app');
      final resp = await req.close().timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) {
        _showToast(_t('تعذّر التحقق من التحديثات', 'Could not check for updates'),
            isError: true);
        return;
      }
      final body = await resp.transform(utf8.decoder).join();
      final data = jsonDecode(body) as Map<String, dynamic>;
      final title = data['name']?.toString() ?? 'Latest Release';
      final htmlUrl = data['html_url']?.toString() ??
          'https://github.com/kemyares/saree-share/releases';
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(_t('تحديثات سريع', 'Saree Updates')),
          content: Text(
              '${_t('أحدث نسخة متاحة على GitHub:', 'Latest release on GitHub:')}\n\n$title\n\n$htmlUrl'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(_t('إغلاق', 'Close')),
            ),
            FilledButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: htmlUrl));
                Navigator.pop(ctx);
                _showToast(_t('تم نسخ رابط التحميل', 'Download link copied'));
              },
              icon: const Icon(Icons.copy, size: 18),
              label: Text(_t('نسخ الرابط', 'Copy Link')),
            ),
          ],
        ),
      );
    } catch (_) {
      _showToast(_t('لا يوجد اتصال بالإنترنت', 'No internet connection'),
          isError: true);
    } finally {
      client.close(force: true);
    }
  }

  int _tabIndex = 0;
  String _deviceName = 'جهازي';
  String _roomCode = '482-915';
  String _localIp = 'غير متصل بـ Wi-Fi';
  bool _privateRoom = false;
  bool _autoAccept = false;
  String _roomPassword = '';

  List<InstalledApp> _apps = [];
  String _appQuery = '';
  bool _sortAppsBySize = false;
  bool _loadingApps = false;
  final List<QueuedFile> _queue = [];
  final List<TransferRecord> _history = [];

  bool _checkingSharedFiles = false;
  bool _sharedFilesCheckQueued = false;

  bool _isSending = false;
  double _sendProgress = 0;
  String _sendStatus = '';
  String _sendSpeed = '';
  String _sendEta = '';

  HttpServer? _server;
  bool _serverRunning = false;

  RawDatagramSocket? _udpSocket;
  Timer? _udpTimer;
  final Map<String, Map<String, String>> _discoveredDevices = {};

  late final AnimationController _radarCtrl;
  final TextEditingController _targetIpController =
      TextEditingController(text: 'http://192.168.1.10:8080');
  final TextEditingController _passwordController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _radarCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
    _loadSettings();
    _detectLocalIp();
    _loadInstalledApps();
    // Files shared while the app is already running: Kotlin notifies us
    // when the background copy finishes, so they appear without a restart.
    _apkChannel.setMethodCallHandler((call) async {
      if (call.method == 'sharedFilesReady') {
        await _checkSharedFiles();
      }
    });
    _checkSharedFiles();
    _startUdpDiscovery();
  }

  @override
  void dispose() {
    _apkChannel.setMethodCallHandler(null);
    _udpTimer?.cancel();
    _udpSocket?.close();
    _radarCtrl.dispose();
    _server?.close(force: true);
    _targetIpController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _startUdpDiscovery() async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        8081,
        reuseAddress: true,
        reusePort: false,
      );
      socket.broadcastEnabled = true;
      _udpSocket = socket;

      socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg == null) return;
          try {
            final msg = utf8.decode(dg.data);
            final data = jsonDecode(msg) as Map<String, dynamic>;
            final url = data['url']?.toString() ?? '';
            final name = data['name']?.toString() ?? 'جهاز قريب';
            final code = data['code']?.toString() ?? '';
            if (url.isNotEmpty && url != _localIp && mounted) {
              setState(() {
                _discoveredDevices[url] = {
                  'name': name,
                  'url': url,
                  'code': code,
                };
              });
            }
          } catch (_) {}
        }
      });

      _udpTimer = Timer.periodic(const Duration(milliseconds: 1000), (_) {
        if (_localIp.startsWith('http://')) {
          final payload = jsonEncode({
            'name': _deviceName,
            'url': _localIp,
            'code': _roomCode,
          });
          try {
            socket.send(
              utf8.encode(payload),
              InternetAddress('255.255.255.255'),
              8081,
            );
          } catch (_) {}
        }
      });
    } catch (_) {}
  }

  bool _isScanning = false;
  bool _cancelSend = false;
  bool _hotspotActive = false;
  String _hotspotSsid = '';
  String _hotspotPassword = '';

  Future<void> _toggleHotspot() async {
    try {
      if (_hotspotActive) {
        await _apkChannel.invokeMethod('stopHotspot');
        if (mounted) {
          setState(() {
            _hotspotActive = false;
            _hotspotSsid = '';
            _hotspotPassword = '';
          });
        }
        _showToast('تم إيقاف الشبكة المباشرة');
        return;
      }
      final res = await _apkChannel.invokeMethod('startHotspot');
      if (res is Map && mounted) {
        setState(() {
          _hotspotActive = true;
          _hotspotSsid = res['ssid']?.toString() ?? '';
          _hotspotPassword = res['password']?.toString() ?? '';
        });
        _showToast('تم إنشاء شبكة مباشرة: $_hotspotSsid');
      }
    } on PlatformException catch (e) {
      _showToast('تعذّر تشغيل الهوتسبوت: ${e.message}', isError: true);
    }
  }

  Future<void> _scanLocalSubnet() async {
    if (_isScanning) return;
    await _detectLocalIp();
    final match = RegExp(r'http://(\d+\.\d+\.\d+)\.\d+:8080').firstMatch(_localIp);
    if (match == null) {
      _showToast('تأكد من الاتصال بشبكة Wi-Fi أو Hotspot أولاً', isError: true);
      return;
    }
    final prefix = match.group(1)!;
    setState(() => _isScanning = true);
    int found = 0;

    try {
      for (int start = 1; start <= 254; start += 32) {
        final end = min(start + 31, 254);
        final futures = <Future<void>>[];
        for (int host = start; host <= end; host++) {
          final url = 'http://$prefix.$host:8080';
          if (url == _localIp) continue;
          futures.add(() async {
            final client = HttpClient()
              ..connectionTimeout = const Duration(milliseconds: 350);
            try {
              final req = await client.getUrl(Uri.parse('$url/info'));
              final resp = await req.close().timeout(const Duration(milliseconds: 450));
              if (resp.statusCode == 200) {
                final body = await resp.transform(utf8.decoder).join();
                final data = jsonDecode(body) as Map<String, dynamic>;
                if (data['app'] == 'saree' && mounted) {
                  found++;
                  setState(() {
                    _discoveredDevices[url] = {
                      'name': data['name']?.toString() ?? 'جهاز قريب',
                      'url': url,
                      'code': data['code']?.toString() ?? '',
                      'locked': data['locked'] == true ? '1' : '0',
                    };
                  });
                }
              }
            } catch (_) {
            } finally {
              client.close(force: true);
            }
          }());
        }
        await Future.wait(futures);
      }
      if (mounted) {
        _showToast(found > 0
            ? 'تم اكتشاف $found جهاز على الشبكة ⚡'
            : 'لم يتم العثور على أجهزة أخرى تفتح تطبيق سريع');
      }
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final savedHistory = prefs.getString('saree_history');
    List<TransferRecord> loaded = [];
    if (savedHistory != null) {
      try {
        final list = jsonDecode(savedHistory) as List<dynamic>;
        loaded = list
            .map((e) => TransferRecord.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _deviceName = prefs.getString('saree_device_name') ?? 'جهازي';
      _privateRoom = prefs.getBool('saree_private_room') ?? false;
      _autoAccept = prefs.getBool('saree_auto_accept') ?? false;
      _roomPassword = prefs.getString('saree_room_password') ?? '';
      _passwordController.text = _roomPassword;
      _history
        ..clear()
        ..addAll(loaded);
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saree_device_name', _deviceName);
    await prefs.setBool('saree_private_room', _privateRoom);
    await prefs.setBool('saree_auto_accept', _autoAccept);
    await prefs.setString('saree_room_password', _roomPassword);
    await prefs.setString(
      'saree_history',
      jsonEncode(_history.take(100).map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _detectLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback &&
              (addr.address.startsWith('192.168.') ||
                  addr.address.startsWith('10.') ||
                  addr.address.startsWith('172.'))) {
            if (mounted) {
              setState(() => _localIp = 'http://${addr.address}:8080');
            }
            return;
          }
        }
      }
      if (interfaces.isNotEmpty && interfaces.first.addresses.isNotEmpty) {
        if (mounted) {
          setState(() =>
              _localIp = 'http://${interfaces.first.addresses.first.address}:8080');
        }
      }
    } catch (_) {}
  }

  Future<void> _checkSharedFiles() async {
    // Serialize checks: a notification arriving mid-check queues one more
    // pass instead of racing, and getSharedFiles drains natively, so no
    // file can be added twice.
    if (_checkingSharedFiles) {
      _sharedFilesCheckQueued = true;
      return;
    }
    _checkingSharedFiles = true;
    try {
      final List<dynamic> result =
          await _apkChannel.invokeMethod('getSharedFiles');
      if (result.isEmpty || !mounted) return;
      var added = 0;
      setState(() {
        for (final item in result) {
          if (item is Map) {
            final name = item['name']?.toString() ?? 'file';
            final path = item['path']?.toString() ?? '';
            final sizeBytes = (item['sizeBytes'] as num?)?.toInt() ?? 0;
            if (path.isNotEmpty) {
              _queue.add(QueuedFile(
                name: name,
                path: path,
                sizeBytes: sizeBytes,
              ));
              added++;
            }
          }
        }
        if (added > 0) _tabIndex = 0;
      });
      if (added > 0) {
        _showToast('تمت إضافة $added ملف مشارك لقائمة الإرسال');
      }
    } catch (_) {
    } finally {
      _checkingSharedFiles = false;
      if (_sharedFilesCheckQueued) {
        _sharedFilesCheckQueued = false;
        _checkSharedFiles();
      }
    }
  }

  void _showToast(String msg, {bool isError = false}) {
    if (!mounted) return;
    if (isError) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.lightImpact();
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor:
            isError ? const Color(0xFFEF4444) : const Color(0xFF10B981),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Future<void> _loadInstalledApps() async {
    setState(() => _loadingApps = true);
    try {
      final List<dynamic> result =
          await _apkChannel.invokeMethod('getInstalledApps');
      if (mounted) {
        setState(() {
          _apps = result.map((e) => InstalledApp.fromMap(e)).toList();
        });
      }
    } on PlatformException catch (e) {
      _showToast('تعذّر قراءة التطبيقات: ${e.message}', isError: true);
    } finally {
      if (mounted) setState(() => _loadingApps = false);
    }
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null) return;
    setState(() {
      for (final f in result.files) {
        if (f.path != null) {
          _queue.add(QueuedFile(
            name: f.name,
            path: f.path!,
            sizeBytes: f.size,
          ));
        }
      }
    });
  }

  Future<void> _sendQueue() async {
    if (_isSending) return;
    if (_queue.isEmpty) {
      _showToast('اختار ملف واحد على الأقل الأول!', isError: true);
      return;
    }

    final targetUrl = _targetIpController.text.trim();
    if (targetUrl.isEmpty) {
      _showToast('اكتب عنوان IP الجهاز المستقبِل', isError: true);
      return;
    }

    setState(() {
      _isSending = true;
      _cancelSend = false;
      _sendProgress = 0;
      _sendStatus = 'جاري تجهيز الإرسال...';
      _sendSpeed = '';
      _sendEta = '';
    });

    for (final item in List<QueuedFile>.from(_queue)) {
      if (_cancelSend) break;
      setState(() => _sendStatus = 'جاري إرسال ${item.name}...');
      final ok = await _sendFileRawStream(item.path, item.name, item.sizeLabel);
      if (ok) {
        if (item.path.contains('/cache/')) {
          try {
            final f = File(item.path);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
        setState(() => _queue.remove(item));
      }
    }

    if (mounted) {
      setState(() {
        _isSending = false;
        _sendStatus = '';
        _sendSpeed = '';
        _sendEta = '';
        _sendProgress = 0;
      });
    }
  }

  /// Sends file as raw binary stream (no multipart framing overhead/corruption)
  /// with live byte-by-byte progress, speed (MB/s), and ETA.
  Future<bool> _sendFileRawStream(
      String path, String displayName, String sizeLabel) async {
    final file = File(path);
    if (!await file.exists()) {
      _showToast('الملف غير موجود: $displayName', isError: true);
      return false;
    }

    final totalBytes = await file.length();
    final digest = await sha256.bind(file.openRead()).first;
    final url = Uri.parse('${_targetIpController.text.trim()}/upload');
    final client = HttpClient();

    try {
      final req = await client.postUrl(url);
      req.headers.set('content-type', 'application/octet-stream');
      req.headers.set('x-file-name', Uri.encodeComponent(displayName));
      req.headers.set('x-sender-name', Uri.encodeComponent(_deviceName));
      req.headers.set('x-file-size', totalBytes.toString());
      req.headers.set('x-sha256', digest.toString());
      if (_roomPassword.isNotEmpty) {
        req.headers.set('x-room-password', _roomPassword);
      }
      req.contentLength = totalBytes;

      int sentBytes = 0;
      final sw = Stopwatch()..start();

      await for (final chunk in file.openRead()) {
        if (_cancelSend) {
          client.close(force: true);
          _showToast('تم إلغاء الإرسال');
          return false;
        }
        req.add(chunk);
        sentBytes += chunk.length;
        final elapsedSec = max(sw.elapsedMilliseconds / 1000.0, 0.05);
        final speedMb = (sentBytes / (1024 * 1024)) / elapsedSec;
        final remainingBytes = max(totalBytes - sentBytes, 0);
        final etaSec = speedMb > 0
            ? (remainingBytes / (1024 * 1024)) / speedMb
            : 0.0;

        if (mounted) {
          setState(() {
            _sendProgress = totalBytes > 0 ? sentBytes / totalBytes : 1;
            _sendSpeed = '${speedMb.toStringAsFixed(1)} MB/s';
            _sendEta = 'المتبقي: ${etaSec.ceil()} ث';
          });
        }
      }

      final resp = await req.close();
      await resp.drain<void>();

      if (resp.statusCode == 200) {
        setState(() {
          _history.insert(
            0,
            TransferRecord(
              name: displayName,
              sizeLabel: sizeLabel,
              isSent: true,
              peer: _targetIpController.text.trim(),
              timeLabel: 'الآن',
              filePath: path,
            ),
          );
        });
        await _saveSettings();
        _showToast('تم إرسال $displayName بنجاح ⚡');
        return true;
      } else if (resp.statusCode == 403) {
        _showToast('تم رفض الملف من الطرف الآخر', isError: true);
        return false;
      } else {
        _showToast('فشل الإرسال (${resp.statusCode}) - تأكد من كلمة السر',
            isError: true);
        return false;
      }
    } catch (e) {
      _showToast('تعذّر الاتصال بالجهاز المستقبِل', isError: true);
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<Directory> _resolveDownloadDirectory() async {
    if (Platform.isAndroid) {
      final downloads = Directory('/storage/emulated/0/Download/SareeShare');
      try {
        if (!await downloads.exists()) {
          await downloads.create(recursive: true);
        }
        return downloads;
      } catch (_) {}
      final fallback = Directory('/storage/emulated/0/Download');
      if (await fallback.exists()) {
        return fallback;
      }
    }
    final docs = await getApplicationDocumentsDirectory();
    final folder = Directory('${docs.path}/SareeShare');
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    return folder;
  }

  Future<bool> _askIncomingApproval(
      String sender, String fileName, String sizeLabel) async {
    if (!mounted) return false;
    final res = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('📥 طلب استقبال ملف'),
        content: Text(
          'يريد "$sender" إرسال:\n\n$fileName\nالحجم: $sizeLabel',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('رفض',
                style: TextStyle(color: Color(0xFFEF4444))),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
            ),
            child: const Text('قبول وحفظ'),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<void> _toggleReceiveServer() async {
    if (_serverRunning) {
      await _server?.close(force: true);
      setState(() {
        _server = null;
        _serverRunning = false;
      });
      _showToast('تم إيقاف وضع الاستقبال');
      return;
    }

    await _detectLocalIp();
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
      setState(() {
        _server = server;
        _serverRunning = true;
      });
      _showToast('وضع الاستقبال جاهز على $_localIp');

      server.listen((HttpRequest req) async {
        File? partialFile;
        IOSink? activeSink;
        var uploadCompleted = false;
        try {
        if (req.method == 'POST' && req.uri.path == '/upload') {
          if (_privateRoom &&
              _roomPassword.isNotEmpty &&
              req.headers.value('x-room-password') != _roomPassword) {
            req.response
              ..statusCode = HttpStatus.unauthorized
              ..write('Invalid room password')
              ..close();
            _showToast('تم رفض اتصال بكلمة سر خاطئة', isError: true);
            return;
          }

          final rawName = req.headers.value('x-file-name') ??
              'file_${DateTime.now().millisecondsSinceEpoch}';
          final fileName = _safeReceivedFileName(rawName);
          final sender = Uri.decodeComponent(
              req.headers.value('x-sender-name') ?? 'جهاز قريب');
          final declaredSize =
              int.tryParse(req.headers.value('x-file-size') ?? '') ?? 0;
          final sizeLabel = declaredSize > 0
              ? '${(declaredSize / (1024 * 1024)).toStringAsFixed(1)} MB'
              : 'غير معروف';

          if (declaredSize > _maxUploadBytes ||
              req.contentLength > _maxUploadBytes) {
            req.response
              ..statusCode = HttpStatus.requestEntityTooLarge
              ..write('File too large')
              ..close();
            _showToast('تم رفض $fileName: الحجم أكبر من الحد المسموح',
                isError: true);
            return;
          }

          if (!_autoAccept) {
            final approved =
                await _askIncomingApproval(sender, fileName, sizeLabel);
            if (!approved) {
              req.response
                ..statusCode = HttpStatus.forbidden
                ..write('Rejected by user')
                ..close();
              _showToast('تم رفض $fileName');
              return;
            }
          }

          final dir = await _resolveDownloadDirectory();
          final outFile = await _reserveUniqueReceivedFile(dir, fileName);
          partialFile = outFile;
          final savedName = outFile.path.split('/').last;
          final sink = outFile.openWrite();
          activeSink = sink;
          var receivedBytes = 0;
          var tooLarge = false;
          await for (final chunk in req) {
            receivedBytes += chunk.length;
            if (receivedBytes > _maxUploadBytes) {
              tooLarge = true;
              break;
            }
            sink.add(chunk);
          }
          await sink.flush();
          await sink.close();
          activeSink = null;

          if (tooLarge) {
            if (await outFile.exists()) await outFile.delete();
            partialFile = null;
            req.response
              ..statusCode = HttpStatus.requestEntityTooLarge
              ..write('File too large')
              ..close();
            _showToast('تم رفض $fileName: الحجم أكبر من الحد المسموح',
                isError: true);
            return;
          }

          final sizeBytes = await outFile.length();
          if (declaredSize > 0 && sizeBytes != declaredSize) {
            if (await outFile.exists()) await outFile.delete();
            partialFile = null;
            req.response
              ..statusCode = HttpStatus.badRequest
              ..write('Incomplete upload')
              ..close();
            _showToast('⚠️ وصل ملف $fileName ناقص وتم حذفه',
                isError: true);
            return;
          }
          final sizeMb = (sizeBytes / (1024 * 1024)).toStringAsFixed(1);
          final expectedHash = req.headers.value('x-sha256');
          if (expectedHash != null && expectedHash.isNotEmpty) {
            final actualHash = (await sha256.bind(outFile.openRead()).first).toString();
            if (actualHash != expectedHash) {
              if (await outFile.exists()) await outFile.delete();
              partialFile = null;
              req.response
                ..statusCode = HttpStatus.unprocessableEntity
                ..write('SHA-256 mismatch')
                ..close();
              _showToast('⚠️ تحذير: ملف $fileName لم يطابق بصمة SHA-256 وتم حذفه',
                  isError: true);
              return;
            }
          }
          uploadCompleted = true;

          req.response
            ..statusCode = HttpStatus.ok
            ..write('OK')
            ..close();

          if (mounted) {
            setState(() {
              _history.insert(
                0,
                TransferRecord(
                  name: savedName,
                  sizeLabel: '$sizeMb MB',
                  isSent: false,
                  peer: sender,
                  timeLabel: 'الآن',
                  filePath: outFile.path,
                ),
              );
            });
            await _saveSettings();
            _showToast('📥 تم حفظ $savedName في Downloads');
          }
        } else if (req.method == 'POST' && req.uri.path == '/text') {
          if (_privateRoom &&
              _roomPassword.isNotEmpty &&
              req.headers.value('x-room-password') != _roomPassword) {
            req.response
              ..statusCode = HttpStatus.unauthorized
              ..write('Invalid room password')
              ..close();
            _showToast('تم رفض نص بكلمة سر خاطئة', isError: true);
            return;
          }
          final bodyBytes = <int>[];
          var textTooLarge = false;
          await for (final chunk in req) {
            bodyBytes.addAll(chunk);
            if (bodyBytes.length > _maxTextBytes) {
              textTooLarge = true;
              break;
            }
          }
          if (textTooLarge) {
            req.response
              ..statusCode = HttpStatus.requestEntityTooLarge
              ..write('Text too large')
              ..close();
            _showToast('تم رفض نص أكبر من الحد المسموح', isError: true);
            return;
          }
          final body = utf8.decode(bodyBytes);
          final sender = Uri.decodeComponent(
              req.headers.value('x-sender-name') ?? 'جهاز قريب');
          req.response
            ..statusCode = HttpStatus.ok
            ..write('OK')
            ..close();
          if (mounted) {
            _showReceivedTextDialog(sender, body);
          }
        } else if (req.method == 'GET' && req.uri.path == '/files') {
          if (_privateRoom &&
              _roomPassword.isNotEmpty &&
              req.headers.value('x-room-password') != _roomPassword &&
              req.uri.queryParameters['pwd'] != _roomPassword) {
            req.response
              ..statusCode = HttpStatus.unauthorized
              ..write('Invalid room password')
              ..close();
            return;
          }
          final dir = await _resolveDownloadDirectory();
          final files = <Map<String, dynamic>>[];
          if (await dir.exists()) {
            await for (final entity in dir.list()) {
              if (entity is File) {
                final name = entity.uri.pathSegments.last;
                final len = await entity.length();
                files.add({'name': name, 'size': len});
              }
            }
          }
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'files': files}));
          await req.response.close();
        } else if (req.method == 'GET' && req.uri.path == '/download') {
          if (_privateRoom &&
              _roomPassword.isNotEmpty &&
              req.headers.value('x-room-password') != _roomPassword &&
              req.uri.queryParameters['pwd'] != _roomPassword) {
            req.response
              ..statusCode = HttpStatus.unauthorized
              ..write('Invalid room password')
              ..close();
            return;
          }
          final rawName = req.uri.queryParameters['name'] ?? '';
          final safeName = rawName
              .replaceAll(RegExp(r'[/\\]'), '_')
              .replaceAll('..', '_')
              .trim();
          final dir = await _resolveDownloadDirectory();
          final file = File('${dir.path}/$safeName');
          if (safeName.isEmpty || !await file.exists()) {
            req.response
              ..statusCode = HttpStatus.notFound
              ..write('File not found')
              ..close();
            return;
          }
          req.response.headers.contentType = ContentType.binary;
          req.response.headers.set(
            'Content-Disposition',
            'attachment; filename="${Uri.encodeComponent(safeName)}"',
          );
          req.response.contentLength = await file.length();
          await req.response.addStream(file.openRead());
          await req.response.close();
        } else if (req.method == 'GET' && req.uri.path == '/info') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'app': 'saree',
            'name': _deviceName,
            'url': _localIp,
            'code': _roomCode,
            'locked': _privateRoom && _roomPassword.isNotEmpty,
          }));
          await req.response.close();
        } else {
          final safeTitle = const HtmlEscape().convert(_deviceName);
          req.response.headers.contentType = ContentType.html;
          req.response.write('''<!DOCTYPE html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>سريع | $safeTitle</title>
<style>
*{box-sizing:border-box}body{font-family:system-ui,-apple-system,sans-serif;background:linear-gradient(135deg,#070a14,#0f172a,#162447);color:#f1f5f9;margin:0;padding:16px;min-height:100vh}
.wrap{max-width:520px;margin:0 auto}
.card{background:rgba(22,32,58,.92);border:1px solid rgba(255,255,255,.1);border-radius:18px;padding:18px;margin-bottom:14px}
h1{font-size:20px;margin:0 0 4px}p.sub{color:#94a3b8;font-size:12.5px;margin:0 0 12px}
.drop{border:2px dashed rgba(59,130,246,.55);border-radius:14px;padding:22px;text-align:center;background:rgba(59,130,246,.08);cursor:pointer}
input[type=password],textarea{width:100%;margin-top:10px;padding:11px;border-radius:12px;border:1px solid rgba(255,255,255,.14);background:#0b1020;color:#fff;font-family:inherit;font-size:14px}
button{width:100%;margin-top:10px;padding:11px;border-radius:12px;border:none;background:linear-gradient(135deg,#3b82f6,#06b6d4);color:#fff;font-weight:700;font-size:14px;cursor:pointer}
button.sec{background:#1e293b;border:1px solid rgba(255,255,255,.12)}
.bar{height:8px;background:rgba(255,255,255,.1);border-radius:99px;overflow:hidden;margin-top:10px;display:none}
.fill{height:100%;width:0;background:linear-gradient(90deg,#3b82f6,#10b981);transition:width .15s}
.st{margin-top:8px;font-size:12.5px;color:#93c5fd}
.fi{display:flex;align-items:center;justify-content:space-between;gap:10px;padding:10px;background:#0b1020;border:1px solid rgba(255,255,255,.08);border-radius:12px;margin-top:8px}
.fi a{color:#38bdf8;text-decoration:none;font-weight:700;font-size:12.5px;white-space:nowrap}
.fn{font-size:13px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
</style></head>
<body><div class="wrap">
<div class="card"><h1>⚡ سريع | $safeTitle</h1><p class="sub">مشاركة الملفات والنصوص مباشرة عبر المتصفح بدون تثبيت التطبيق</p>
<input type="password" id="pwd" placeholder="كلمة سر الغرفة (اتركها فارغة إن لم توجد)"></div>
<div class="card"><h3>📤 إرسال ملفات إلى الهاتف</h3>
<div class="drop" onclick="document.getElementById('f').click()" ondragover="event.preventDefault()" ondrop="event.preventDefault();uploadFiles(event.dataTransfer.files)">اضغط أو اسحب الملفات هنا</div>
<input type="file" id="f" multiple hidden onchange="uploadFiles(this.files)">
<div class="bar" id="bar"><div class="fill" id="fill"></div></div>
<div class="st" id="st"></div></div>
<div class="card"><h3>📝 إرسال نص أو رابط</h3>
<textarea id="txt" rows="3" placeholder="اكتب رسالة أو الصق رابطاً..."></textarea>
<button onclick="sendText()">إرسال النص</button>
<div class="st" id="tst"></div></div>
<div class="card"><h3>📥 ملفات مجلد SareeShare</h3>
<button class="sec" onclick="loadFiles()">🔄 تحديث قائمة الملفات</button>
<div id="flist"></div></div>
</div>
<script>
const fmt=b=>b<1024?b+' B':b<1048576?(b/1024).toFixed(1)+' KB':(b/1048576).toFixed(1)+' MB';
async function uploadFiles(files){
 if(!files||!files.length)return;
 const pwd=document.getElementById('pwd').value;
 const st=document.getElementById('st'),bar=document.getElementById('bar'),fill=document.getElementById('fill');
 bar.style.display='block';
 for(const f of files){
  await new Promise(res=>{
   const xhr=new XMLHttpRequest();
   xhr.open('POST','/upload');
   xhr.setRequestHeader('x-file-name',encodeURIComponent(f.name));
   xhr.setRequestHeader('x-sender-name',encodeURIComponent('متصفح الويب'));
   xhr.setRequestHeader('x-file-size',String(f.size));
   if(pwd)xhr.setRequestHeader('x-room-password',pwd);
   xhr.upload.onprogress=e=>{if(e.lengthComputable){const p=Math.round(e.loaded/e.total*100);fill.style.width=p+'%';st.textContent='جاري إرسال '+f.name+' ('+p+'%)';}};
   xhr.onload=()=>{st.textContent=xhr.status===200?'✅ تم إرسال '+f.name:'❌ خطأ ('+xhr.status+')';res();};
   xhr.onerror=()=>{st.textContent='❌ فشل الاتصال';res();};
   xhr.send(f);
  });
 }
 loadFiles();
}
async function sendText(){
 const txt=document.getElementById('txt').value.trim(),pwd=document.getElementById('pwd').value,tst=document.getElementById('tst');
 if(!txt){tst.textContent='اكتب نصاً أولاً';return;}
 const h={'content-type':'text/plain; charset=utf-8','x-sender-name':encodeURIComponent('متصفح الويب')};
 if(pwd)h['x-room-password']=pwd;
 const r=await fetch('/text',{method:'POST',headers:h,body:txt});
 tst.textContent=r.ok?'✅ تم إرسال النص بنجاح':'❌ خطأ ('+r.status+')';
 if(r.ok)document.getElementById('txt').value='';
}
async function loadFiles(){
 const pwd=document.getElementById('pwd').value,el=document.getElementById('flist');
 const q=pwd?'?pwd='+encodeURIComponent(pwd):'';
 const r=await fetch('/files'+q);
 if(!r.ok){el.innerHTML='<div class="st">❌ أدخل كلمة سر الغرفة الصحيحة ('+r.status+')</div>';return;}
 const data=await r.json();
 if(!data.files.length){el.innerHTML='<div class="st">لا توجد ملفات في المجلد بعد</div>';return;}
 el.innerHTML=data.files.map(f=>'<div class="fi"><div class="fn">'+f.name+' <span style="color:#94a3b8">('+fmt(f.size)+')</span></div><a href="/download?name='+encodeURIComponent(f.name)+(pwd?'&pwd='+encodeURIComponent(pwd):'')+'">⬇ تحميل</a></div>').join('');
}
loadFiles();
</script></body></html>''');
          await req.response.close();
        }
        } catch (e) {
          try {
            await activeSink?.close();
          } catch (_) {}
          final fileToDelete = partialFile;
          if (!uploadCompleted && fileToDelete != null) {
            try {
              if (await fileToDelete.exists()) await fileToDelete.delete();
            } catch (_) {}
          }
          try {
            req.response
              ..statusCode = HttpStatus.internalServerError
              ..write('Receive failed');
            await req.response.close();
          } catch (_) {}
          _showToast(
              fileToDelete != null && !uploadCompleted
                  ? 'حدث خطأ أثناء الاستقبال وتم حذف الملف الناقص'
                  : 'حدث خطأ أثناء الاستقبال',
              isError: true);
        }
      });
    } catch (e) {
      _showToast('تعذّر تشغيل السيرفر: $e', isError: true);
    }
  }

  String get _queueTotalSizeLabel {
    final total = _queue.fold<int>(0, (sum, f) => sum + f.sizeBytes);
    if (total < 1024) return '$total B';
    if (total < 1024 * 1024) {
      return '${(total / 1024).toStringAsFixed(1)} KB';
    }
    return '${(total / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  void _showReceivedTextDialog(String sender, String text) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('📋 نص / رابط من $sender'),
        content: SelectableText(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إغلاق'),
          ),
          FilledButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              Navigator.pop(ctx);
              _showToast('تم نسخ النص بنجاح');
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('نسخ'),
          ),
        ],
      ),
    );
  }

  void _sendTextDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('📝 إرسال نص أو رابط سريع'),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'اكتب رسالة أو الصق رابطاً هنا...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final data = await Clipboard.getData(Clipboard.kTextPlain);
              if (data?.text != null) {
                ctrl.text = data!.text!;
              }
            },
            child: const Text('لصق'),
          ),
          FilledButton.icon(
            onPressed: () async {
              final text = ctrl.text.trim();
              if (text.isEmpty) return;
              Navigator.pop(ctx);
              final target = _targetIpController.text.trim();
              final client = HttpClient();
              try {
                final req = await client.postUrl(Uri.parse('$target/text'));
                req.headers.set('content-type', 'text/plain; charset=utf-8');
                req.headers.set('x-sender-name', Uri.encodeComponent(_deviceName));
                if (_roomPassword.isNotEmpty) {
                  req.headers.set('x-room-password', _roomPassword);
                }
                req.add(utf8.encode(text));
                final resp = await req.close();
                await resp.drain<void>();
                if (resp.statusCode == 200) {
                  _showToast('تم إرسال النص بنجاح ⚡');
                } else {
                  _showToast('فشل إرسال النص (${resp.statusCode})', isError: true);
                }
              } catch (_) {
                _showToast('تعذّر إرسال النص للجهاز المستقبِل', isError: true);
              } finally {
                client.close(force: true);
              }
            },
            icon: const Icon(Icons.send, size: 18),
            label: const Text('إرسال'),
          ),
        ],
      ),
    );
  }

  void _renameDeviceDialog() {
    final ctrl = TextEditingController(text: _deviceName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تغيير اسم الجهاز'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'اكتب اسم جهازك على الشبكة',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () async {
              final val = ctrl.text.trim();
              if (val.isNotEmpty) {
                setState(() => _deviceName = val);
                await _saveSettings();
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  void _generateRoomCode() {
    final rng = Random();
    final a = 100 + rng.nextInt(900);
    final b = 100 + rng.nextInt(900);
    setState(() => _roomCode = '$a-$b');
    _showToast('تم إنشاء كود ربط جديد');
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildSendTab(),
      _buildAppsTab(),
      _buildReceiveTab(),
      _buildHistoryTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: const LinearGradient(
                  colors: [Color(0xFF3B82F6), Color(0xFF06B6D4)],
                ),
              ),
              child: const Center(
                child: Text('⚡', style: TextStyle(fontSize: 19)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'سريع | Saree',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    '$_deviceName • نقل الملفات والتطبيقات بسرعة',
                    style: TextStyle(
                      fontSize: 11,
                      color: widget.isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF475569),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _t('الإعدادات', 'Settings'),
            onPressed: () {
              showModalBottomSheet(
                context: context,
                showDragHandle: true,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                ),
                builder: (ctx) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    children: [
                      Text(
                        _t('إعدادات سريع | Saree', 'Saree Settings'),
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 10),
                      ListTile(
                        leading: const Icon(Icons.phone_android),
                        title: Text(_t('اسم الجهاز', 'Device Name')),
                        subtitle: Text(_deviceName),
                        trailing: const Icon(Icons.edit_rounded),
                        onTap: () {
                          Navigator.pop(ctx);
                          _renameDeviceDialog();
                        },
                      ),
                      ListTile(
                        leading: Icon(widget.isDark
                            ? Icons.light_mode_rounded
                            : Icons.dark_mode_rounded),
                        title: Text(_t('المظهر', 'Theme')),
                        subtitle: Text(widget.isDark
                            ? _t('الوضع الداكن (Glass)', 'Dark Glass')
                            : _t('الوضع الفاتح (Glass)', 'Light Glass')),
                        onTap: () {
                          widget.onToggleTheme();
                          Navigator.pop(ctx);
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.language_rounded),
                        title: Text(_t('اللغة', 'Language')),
                        subtitle: Text(widget.isArabic ? 'العربية' : 'English'),
                        onTap: () {
                          widget.onToggleLocale();
                          Navigator.pop(ctx);
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.radar_rounded),
                        title: Text(_t('فحص الشبكة الآن', 'Scan Network Now')),
                        subtitle: Text(_t(
                            'البحث عن الأجهزة القريبة على الواي فاي',
                            'Discover nearby devices on Wi-Fi')),
                        onTap: () {
                          Navigator.pop(ctx);
                          _scanLocalSubnet();
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.system_update_rounded),
                        title: Text(_t('فحص التحديثات', 'Check for Updates')),
                        subtitle: const Text('GitHub Releases'),
                        onTap: () {
                          Navigator.pop(ctx);
                          _checkForUpdates();
                        },
                      ),
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.delete_outline,
                            color: Color(0xFFEF4444)),
                        title: Text(
                          _t('مسح سجل النقل', 'Clear Transfer History'),
                          style: const TextStyle(color: Color(0xFFEF4444)),
                        ),
                        onTap: () async {
                          setState(() => _history.clear());
                          await _saveSettings();
                          if (ctx.mounted) Navigator.pop(ctx);
                          _showToast(_t('تم مسح السجل', 'History cleared'));
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
            icon: const Icon(Icons.settings_rounded),
          ),
          IconButton(
            tooltip: _t('تبديل الوضع الفاتح / الداكن', 'Toggle theme'),
            onPressed: widget.onToggleTheme,
            icon: Icon(widget.isDark ? Icons.light_mode : Icons.dark_mode),
          ),
        ],
      ),
      body: pages[_tabIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.upload_rounded),
            label: _t('إرسال', 'Send'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.android_rounded),
            label: _t('التطبيقات', 'Apps'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.download_rounded),
            label: _t('استقبال', 'Receive'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.history_rounded),
            label: _t('السجل', 'History'),
          ),
        ],
      ),
    );
  }

  Widget _buildSendTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'رادار الأجهزة القريبة',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    TextButton.icon(
                      onPressed: _isScanning ? null : _scanLocalSubnet,
                      icon: Icon(
                        _isScanning ? Icons.hourglass_top : Icons.radar_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _isScanning ? 'جاري الفحص...' : 'فحص الشبكة',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 155,
                  child: AnimatedBuilder(
                    animation: _radarCtrl,
                    builder: (_, __) {
                      return CustomPaint(
                        painter: _RadarPainter(_radarCtrl.value),
                        child: Center(
                          child: Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: const LinearGradient(
                                colors: [Color(0xFF3B82F6), Color(0xFF06B6D4)],
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF3B82F6)
                                      .withValues(alpha: 0.45),
                                  blurRadius: 18,
                                ),
                              ],
                            ),
                            child: const Center(
                              child: Text('📱', style: TextStyle(fontSize: 24)),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                if (_discoveredDevices.isNotEmpty) ...[
                  const Text(
                    'أجهزة قريبة على نفس الشبكة:',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _discoveredDevices.values.map((d) {
                      final url = d['url'] ?? '';
                      final name = d['name'] ?? 'جهاز';
                      final selected = _targetIpController.text.trim() == url;
                      return ChoiceChip(
                        label: Text('📱 $name'),
                        selected: selected,
                        onSelected: (_) {
                          setState(() => _targetIpController.text = url);
                          _showToast('تم اختيار $name');
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _targetIpController,
                  decoration: InputDecoration(
                    labelText: 'عنوان IP الجهاز المستقبِل',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    prefixIcon: const Icon(Icons.wifi),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'اختر الملفات للإرسال',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          onPressed: _sendTextDialog,
                          icon: const Icon(Icons.text_snippet_outlined, size: 16),
                          label: const Text('نص / رابط',
                              style: TextStyle(fontSize: 12)),
                        ),
                        Text(
                          _queue.isEmpty
                              ? '0 ملف'
                              : '${_queue.length} ملف • $_queueTotalSizeLabel',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF3B82F6),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.photo_rounded, size: 16),
                      label: Text(_t('صور', 'Photos')),
                      onPressed: () async {
                        final res = await FilePicker.platform.pickFiles(
                          type: FileType.image,
                          allowMultiple: true,
                        );
                        if (res == null) return;
                        setState(() {
                          for (final f in res.files) {
                            if (f.path != null) {
                              _queue.add(QueuedFile(
                                  name: f.name, path: f.path!, sizeBytes: f.size));
                            }
                          }
                        });
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.videocam_rounded, size: 16),
                      label: Text(_t('فيديوهات', 'Videos')),
                      onPressed: () async {
                        final res = await FilePicker.platform.pickFiles(
                          type: FileType.video,
                          allowMultiple: true,
                        );
                        if (res == null) return;
                        setState(() {
                          for (final f in res.files) {
                            if (f.path != null) {
                              _queue.add(QueuedFile(
                                  name: f.name, path: f.path!, sizeBytes: f.size));
                            }
                          }
                        });
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.music_note_rounded, size: 16),
                      label: Text(_t('صوتيات', 'Audio')),
                      onPressed: () async {
                        final res = await FilePicker.platform.pickFiles(
                          type: FileType.audio,
                          allowMultiple: true,
                        );
                        if (res == null) return;
                        setState(() {
                          for (final f in res.files) {
                            if (f.path != null) {
                              _queue.add(QueuedFile(
                                  name: f.name, path: f.path!, sizeBytes: f.size));
                            }
                          }
                        });
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.android_rounded, size: 16),
                      label: Text(_t('تطبيقات', 'Apps')),
                      onPressed: () => setState(() => _tabIndex = 1),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.insert_drive_file_rounded, size: 16),
                      label: Text(_t('ملفات', 'Files')),
                      onPressed: _pickFiles,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: _pickFiles,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        vertical: 22, horizontal: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B82F6).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFF3B82F6).withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Column(
                      children: [
                        Text('📁', style: TextStyle(fontSize: 32)),
                        SizedBox(height: 6),
                        Text(
                          'اضغط لاختيار صور، فيديوهات، مستندات أو APK',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_queue.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ..._queue.asMap().entries.map((entry) {
                    final i = entry.key;
                    final f = entry.value;
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.insert_drive_file_rounded,
                          color: Color(0xFF3B82F6)),
                      title: Text(f.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(f.sizeLabel),
                      trailing: IconButton(
                        icon: const Icon(Icons.close, color: Color(0xFFEF4444)),
                        onPressed: () => setState(() => _queue.removeAt(i)),
                      ),
                    );
                  }),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _isSending ? null : _sendQueue,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF3B82F6),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.bolt_rounded),
                        label: const Text(
                          'إرسال الآن',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                    if (_isSending) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _cancelSend = true),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFEF4444),
                        ),
                        icon: const Icon(Icons.close, size: 18),
                        label: const Text('إلغاء'),
                      ),
                    ] else if (_queue.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => setState(() => _queue.clear()),
                        child: const Text('مسح'),
                      ),
                    ],
                  ],
                ),
                if (_isSending) ...[
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          _sendStatus,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${(_sendProgress * 100).round()}%',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF06B6D4),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _sendProgress > 0 ? _sendProgress : null,
                    borderRadius: BorderRadius.circular(8),
                    minHeight: 8,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_sendSpeed, style: const TextStyle(fontSize: 12)),
                      Text(_sendEta, style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAppsTab() {
    final filtered = _appQuery.isEmpty
        ? List<InstalledApp>.from(_apps)
        : _apps
            .where((a) =>
                a.name.toLowerCase().contains(_appQuery.toLowerCase()) ||
                a.packageName.toLowerCase().contains(_appQuery.toLowerCase()))
            .toList();

    if (_sortAppsBySize) {
      filtered.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    }

    if (_loadingApps) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _appQuery = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'ابحث عن تطبيق بالاسم...',
                    prefixIcon: const Icon(Icons.search),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: _sortAppsBySize ? 'مرتّب بالحجم' : 'مرتّب بالاسم',
                onPressed: () =>
                    setState(() => _sortAppsBySize = !_sortAppsBySize),
                icon: Icon(
                  _sortAppsBySize
                      ? Icons.data_usage_rounded
                      : Icons.sort_by_alpha_rounded,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: FilledButton.icon(
                    onPressed: _loadInstalledApps,
                    icon: const Icon(Icons.refresh),
                    label: const Text('تحديث قائمة التطبيقات'),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadInstalledApps,
                  child: ListView.builder(
                    padding: const EdgeInsets.all(14),
                    itemCount: filtered.length,
                    itemBuilder: (context, i) {
                      final app = filtered[i];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                          leading: app.iconBytes != null
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: Image.memory(
                                    app.iconBytes!,
                                    width: 44,
                                    height: 44,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              : Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981)
                                        .withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(Icons.android_rounded,
                                      color: Color(0xFF10B981)),
                                ),
                          title: Text(app.name,
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text('${app.packageName} • ${app.sizeLabel}',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: FilledButton(
                            onPressed: () {
                              setState(() {
                                _queue.add(QueuedFile(
                                  name: '${app.name}.apk',
                                  path: app.apkPath,
                                  sizeBytes: app.sizeBytes,
                                ));
                                _tabIndex = 0;
                              });
                              _showToast('تمت إضافة ${app.name} لقائمة الإرسال');
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF3B82F6),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: const Text('إرسال'),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildReceiveTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Icon(
                  _serverRunning
                      ? Icons.wifi_tethering_rounded
                      : Icons.wifi_off_rounded,
                  size: 52,
                  color: _serverRunning
                      ? const Color(0xFF10B981)
                      : const Color(0xFF94A3B8),
                ),
                const SizedBox(height: 8),
                Text(
                  _serverRunning
                      ? 'أنت مرئي الآن على الشبكة'
                      : 'وضع الاستقبال متوقف',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w800),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: _localIp));
                    _showToast('تم نسخ عنوان جهازك: $_localIp');
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B82F6).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.copy, size: 16, color: Color(0xFF3B82F6)),
                        const SizedBox(width: 8),
                        Text(
                          _localIp,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF3B82F6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: QrImageView(
                    data: '$_localIp|$_roomCode',
                    version: QrVersions.auto,
                    size: 148,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF06B6D4).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFF06B6D4).withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    _roomCode,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 4,
                      color: Color(0xFF06B6D4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _toggleReceiveServer,
                        style: FilledButton.styleFrom(
                          backgroundColor: _serverRunning
                              ? const Color(0xFFEF4444)
                              : const Color(0xFF10B981),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: Icon(_serverRunning
                            ? Icons.stop_rounded
                            : Icons.play_arrow_rounded),
                        label: Text(_serverRunning
                            ? 'إيقاف الاستقبال'
                            : 'تشغيل الاستقبال'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _generateRoomCode,
                      icon: const Icon(Icons.refresh),
                      label: const Text('كود جديد'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '📡 إنشاء شبكة مباشرة (بدون راوتر)',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                const Text(
                  'لو الجهازين مش على نفس الواي فاي، افتح نقطة اتصال مؤقتة وخلي الجهاز التاني يتصل بيها',
                  style: TextStyle(fontSize: 12),
                ),
                if (_hotspotActive) ...[
                  const SizedBox(height: 10),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.wifi, color: Color(0xFF10B981)),
                    title: Text('اسم الشبكة: $_hotspotSsid',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text('كلمة السر: $_hotspotPassword'),
                    trailing: IconButton(
                      icon: const Icon(Icons.copy),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _hotspotPassword));
                        _showToast('تم نسخ كلمة سر الشبكة');
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: _toggleHotspot,
                  icon: Icon(_hotspotActive
                      ? Icons.wifi_tethering_off
                      : Icons.wifi_tethering),
                  label: Text(_hotspotActive
                      ? 'إيقاف الشبكة المباشرة'
                      : 'إنشاء شبكة مباشرة'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('قبول تلقائي من أجهزتي',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle:
                      const Text('قبول الملفات من الأجهزة الموثوقة بدون تأكيد'),
                  value: _autoAccept,
                  onChanged: (v) async {
                    setState(() => _autoAccept = v);
                    await _saveSettings();
                  },
                ),
                const Divider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('🔒 غرفة خاصة بكلمة سر',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle:
                      const Text('منع أي جهاز من الإرسال بدون كلمة السر'),
                  value: _privateRoom,
                  onChanged: (v) async {
                    setState(() {
                      _privateRoom = v;
                      if (!v) _roomPassword = '';
                    });
                    await _saveSettings();
                  },
                ),
                if (_privateRoom) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _passwordController,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: 'كلمة سر الغرفة',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final pwd = _passwordController.text.trim();
                          if (pwd.isEmpty) {
                            _showToast('اكتب كلمة سر الأول!', isError: true);
                            return;
                          }
                          setState(() => _roomPassword = pwd);
                          await _saveSettings();
                          _showToast('🔒 تم تأمين الغرفة بكلمة سر');
                        },
                        child: const Text('حفظ'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _historyFilter = 'all';

  Widget _buildHistoryTab() {
    final items = _history.where((h) {
      if (_historyFilter == 'sent') return h.isSent;
      if (_historyFilter == 'received') return !h.isSent;
      return true;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'سجل النقل (${items.length})',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              if (_history.isNotEmpty)
                TextButton.icon(
                  onPressed: () async {
                    setState(() => _history.clear());
                    await _saveSettings();
                  },
                  icon: const Icon(Icons.delete_outline,
                      color: Color(0xFFEF4444)),
                  label: const Text('مسح السجل',
                      style: TextStyle(color: Color(0xFFEF4444))),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('الكل'),
                selected: _historyFilter == 'all',
                onSelected: (_) => setState(() => _historyFilter = 'all'),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('مرسل'),
                selected: _historyFilter == 'sent',
                onSelected: (_) => setState(() => _historyFilter = 'sent'),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('مستقبَل'),
                selected: _historyFilter == 'received',
                onSelected: (_) => setState(() => _historyFilter = 'received'),
              ),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? const Center(
                  child: Text('لا توجد عمليات نقل بعد'),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final h = items[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        onTap: h.filePath.isEmpty
                            ? null
                            : () => OpenFilex.open(h.filePath),
                        leading: CircleAvatar(
                          backgroundColor: (h.isSent
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFF3B82F6))
                              .withValues(alpha: 0.16),
                          child: Icon(
                            h.isSent ? Icons.upload : Icons.download,
                            color: h.isSent
                                ? const Color(0xFF10B981)
                                : const Color(0xFF3B82F6),
                          ),
                        ),
                        title: Text(h.name,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                            '${h.sizeLabel} • ${h.isSent ? 'إلى' : 'من'} ${h.peer} • ${h.timeLabel}${h.filePath.isNotEmpty ? ' • اضغط للفتح' : ''}'),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: (h.isSent
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFF3B82F6))
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            h.isSent ? 'تم الإرسال' : 'تم الاستقبال',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: h.isSent
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFF3B82F6),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _RadarPainter extends CustomPainter {
  final double progress;
  _RadarPainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = min(size.width, size.height) / 2;

    // Subtle concentric grid rings
    final gridPaint = Paint()
      ..color = const Color(0xFF06B6D4).withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    for (int r = 1; r <= 3; r++) {
      canvas.drawCircle(center, maxRadius * (r / 3), gridPaint);
    }

    // Subtle crosshairs
    canvas.drawLine(
      Offset(center.dx - maxRadius, center.dy),
      Offset(center.dx + maxRadius, center.dy),
      gridPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - maxRadius),
      Offset(center.dx, center.dy + maxRadius),
      gridPaint,
    );

    // Rotating sweep beam
    final angle = progress * 2 * pi;
    final sweepPaint = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: pi / 2,
        colors: [
          const Color(0xFF06B6D4).withValues(alpha: 0.0),
          const Color(0xFF06B6D4).withValues(alpha: 0.35),
        ],
        transform: GradientRotation(angle),
      ).createShader(Rect.fromCircle(center: center, radius: maxRadius));
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: maxRadius),
      angle,
      pi / 2,
      true,
      sweepPaint,
    );

    // Pulsing wave rings
    for (int i = 0; i < 3; i++) {
      final t = (progress + i / 3) % 1.0;
      final radius = 26 + (maxRadius - 26) * t;
      final paint = Paint()
        ..color = const Color(0xFF3B82F6).withValues(alpha: (1 - t) * 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RadarPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
