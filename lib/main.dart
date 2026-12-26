import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

void main() {
  runApp(const SareeApp());
}

class SareeApp extends StatefulWidget {
  const SareeApp({super.key});

  @override
  State<SareeApp> createState() => _SareeAppState();
}

class _SareeAppState extends State<SareeApp> {
  ThemeMode _themeMode = ThemeMode.dark;

  void _toggleTheme() {
    setState(() {
      _themeMode =
          _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'سريع | Saree',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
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
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.black.withValues(alpha: 0.08)),
          ),
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0B1020),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3B82F6),
          brightness: Brightness.dark,
          surface: const Color(0xFF16203A),
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF16203A),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
          ),
        ),
      ),
      home: HomePage(
        isDark: _themeMode == ThemeMode.dark,
        onToggleTheme: _toggleTheme,
      ),
    );
  }
}

class InstalledApp {
  final String name;
  final String packageName;
  final String apkPath;
  final int sizeBytes;

  InstalledApp({
    required this.name,
    required this.packageName,
    required this.apkPath,
    required this.sizeBytes,
  });

  factory InstalledApp.fromMap(Map<dynamic, dynamic> map) {
    return InstalledApp(
      name: map['name']?.toString() ?? 'تطبيق',
      packageName: map['packageName']?.toString() ?? '',
      apkPath: map['apkPath']?.toString() ?? '',
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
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

  TransferRecord({
    required this.name,
    required this.sizeLabel,
    required this.isSent,
    required this.peer,
    required this.timeLabel,
  });
}

class HomePage extends StatefulWidget {
  final bool isDark;
  final VoidCallback onToggleTheme;

  const HomePage({
    super.key,
    required this.isDark,
    required this.onToggleTheme,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  static const _apkChannel = MethodChannel('com.saree.share/apk');

  int _tabIndex = 0;
  String _deviceName = 'جهازي';
  String _roomCode = '482-915';
  bool _privateRoom = false;
  bool _autoAccept = false;
  String _roomPassword = '';

  List<InstalledApp> _apps = [];
  bool _loadingApps = false;
  final List<QueuedFile> _queue = [];
  final List<TransferRecord> _history = [];

  bool _isSending = false;
  double _sendProgress = 0;
  String _sendStatus = '';

  HttpServer? _server;
  bool _serverRunning = false;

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
    _loadInstalledApps();
  }

  @override
  void dispose() {
    _radarCtrl.dispose();
    _server?.close(force: true);
    _targetIpController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _showToast(String msg, {bool isError = false}) {
    if (!mounted) return;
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
      setState(() {
        _apps = result.map((e) => InstalledApp.fromMap(e)).toList();
      });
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
      _sendProgress = 0;
      _sendStatus = 'جاري تجهيز الإرسال...';
    });

    final total = _queue.length;
    int sentCount = 0;

    for (final item in List<QueuedFile>.from(_queue)) {
      setState(() {
        _sendStatus = 'جاري إرسال ${item.name}...';
      });
      final ok = await _sendFilePath(item.path, item.name, item.sizeLabel);
      if (ok) {
        sentCount++;
        _queue.remove(item);
      }
      setState(() {
        _sendProgress = sentCount / total;
      });
    }

    setState(() {
      _isSending = false;
      _sendStatus = '';
      _sendProgress = 0;
    });
  }

  Future<bool> _sendFilePath(
      String path, String displayName, String sizeLabel) async {
    final file = File(path);
    if (!await file.exists()) {
      _showToast('الملف غير موجود: $displayName', isError: true);
      return false;
    }

    final url = Uri.parse('${_targetIpController.text.trim()}/upload');
    try {
      final request = http.MultipartRequest('POST', url)
        ..headers['x-file-name'] = Uri.encodeComponent(displayName)
        ..headers['x-sender-name'] = Uri.encodeComponent(_deviceName);
      if (_roomPassword.isNotEmpty) {
        request.headers['x-room-password'] = _roomPassword;
      }
      request.files.add(await http.MultipartFile.fromPath('file', path));
      final streamed = await request.send();

      if (streamed.statusCode == 200) {
        setState(() {
          _history.insert(
            0,
            TransferRecord(
              name: displayName,
              sizeLabel: sizeLabel,
              isSent: true,
              peer: _targetIpController.text.trim(),
              timeLabel: 'الآن',
            ),
          );
        });
        _showToast('تم إرسال $displayName بنجاح ⚡');
        return true;
      } else {
        _showToast('فشل الإرسال (${streamed.statusCode}) - تأكد من كلمة السر',
            isError: true);
        return false;
      }
    } catch (e) {
      _showToast('تعذّر الاتصال بالجهاز المستقبِل', isError: true);
      return false;
    }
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

    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
      setState(() {
        _server = server;
        _serverRunning = true;
      });
      _showToast('وضع الاستقبال جاهز على المنفذ 8080');

      server.listen((HttpRequest req) async {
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
          final fileName = Uri.decodeComponent(rawName);
          final sender = Uri.decodeComponent(
              req.headers.value('x-sender-name') ?? 'جهاز قريب');

          final dir = await getApplicationDocumentsDirectory();
          final outFile = File('${dir.path}/$fileName');
          final sink = outFile.openWrite();
          await sink.addStream(req);
          await sink.flush();
          await sink.close();

          final sizeBytes = await outFile.length();
          final sizeMb = (sizeBytes / (1024 * 1024)).toStringAsFixed(1);

          req.response
            ..statusCode = HttpStatus.ok
            ..write('OK')
            ..close();

          if (mounted) {
            setState(() {
              _history.insert(
                0,
                TransferRecord(
                  name: fileName,
                  sizeLabel: '$sizeMb MB',
                  isSent: false,
                  peer: sender,
                  timeLabel: 'الآن',
                ),
              );
            });
            _showToast('📥 تم استقبال وحفظ: $fileName');
          }
        } else {
          req.response
            ..statusCode = HttpStatus.ok
            ..write('Saree Share Server Ready')
            ..close();
        }
      });
    } catch (e) {
      _showToast('تعذّر تشغيل السيرفر: $e', isError: true);
    }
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
            onPressed: () {
              final val = ctrl.text.trim();
              if (val.isNotEmpty) {
                setState(() => _deviceName = val);
              }
              Navigator.pop(ctx);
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
                    'نقل ومشاركة الملفات والتطبيقات بسرعة',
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
            tooltip: 'اسم جهازي: $_deviceName',
            onPressed: _renameDeviceDialog,
            icon: const Icon(Icons.phone_android),
          ),
          IconButton(
            tooltip: 'تبديل الوضع الفاتح / الداكن',
            onPressed: widget.onToggleTheme,
            icon: Icon(widget.isDark ? Icons.light_mode : Icons.dark_mode),
          ),
        ],
      ),
      body: pages[_tabIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.upload_rounded),
            label: 'إرسال',
          ),
          NavigationDestination(
            icon: Icon(Icons.android_rounded),
            label: 'التطبيقات',
          ),
          NavigationDestination(
            icon: Icon(Icons.download_rounded),
            label: 'استقبال',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_rounded),
            label: 'السجل',
          ),
        ],
      ),
    );
  }

  Widget _buildSendTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Radar Card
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
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: const Color(0xFF10B981).withValues(alpha: 0.4),
                        ),
                      ),
                      child: const Text(
                        'Wi-Fi محلي جاهز',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF10B981),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 165,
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

        // File Picker / Queue Card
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
                    Text(
                      '${_queue.length} ملف',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF3B82F6),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: _pickFiles,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        vertical: 24, horizontal: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B82F6).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFF3B82F6).withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Column(
                      children: [
                        Text('📁', style: TextStyle(fontSize: 34)),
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
                    if (_queue.isNotEmpty) ...[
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
                  Text(_sendStatus,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _sendProgress > 0 ? _sendProgress : null,
                    borderRadius: BorderRadius.circular(8),
                    minHeight: 8,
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
    if (_loadingApps) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_apps.isEmpty) {
      return Center(
        child: FilledButton.icon(
          onPressed: _loadInstalledApps,
          icon: const Icon(Icons.refresh),
          label: const Text('تحديث قائمة التطبيقات'),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadInstalledApps,
      child: ListView.builder(
        padding: const EdgeInsets.all(14),
        itemCount: _apps.length,
        itemBuilder: (context, i) {
          final app = _apps[i];
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              leading: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.android_rounded,
                    color: Color(0xFF10B981)),
              ),
              title: Text(app.name,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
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
                      ? 'أنت مرئي الآن على الشبكة (منفذ 8080)'
                      : 'وضع الاستقبال متوقف',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w800),
                  textAlign: TextAlign.center,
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
                        label: Text(
                            _serverRunning ? 'إيقاف الاستقبال' : 'تشغيل الاستقبال'),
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
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('قبول تلقائي من أجهزتي',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle:
                      const Text('قبول الملفات من الأجهزة الموثوقة بدون تأكيد'),
                  value: _autoAccept,
                  onChanged: (v) => setState(() => _autoAccept = v),
                ),
                const Divider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('🔒 غرفة خاصة بكلمة سر',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle:
                      const Text('منع أي جهاز من الإرسال بدون كلمة السر'),
                  value: _privateRoom,
                  onChanged: (v) {
                    setState(() {
                      _privateRoom = v;
                      if (!v) _roomPassword = '';
                    });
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
                        onPressed: () {
                          final pwd = _passwordController.text.trim();
                          if (pwd.isEmpty) {
                            _showToast('اكتب كلمة سر الأول!', isError: true);
                            return;
                          }
                          setState(() => _roomPassword = pwd);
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

  Widget _buildHistoryTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'سجل النقل (${_history.length})',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              if (_history.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() => _history.clear()),
                  icon: const Icon(Icons.delete_outline,
                      color: Color(0xFFEF4444)),
                  label: const Text('مسح السجل',
                      style: TextStyle(color: Color(0xFFEF4444))),
                ),
            ],
          ),
        ),
        Expanded(
          child: _history.isEmpty
              ? const Center(
                  child: Text('لا توجد عمليات نقل بعد'),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _history.length,
                  itemBuilder: (context, i) {
                    final h = _history[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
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
                            '${h.sizeLabel} • ${h.isSent ? 'إلى' : 'من'} ${h.peer} • ${h.timeLabel}'),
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

    for (int i = 0; i < 3; i++) {
      final t = (progress + i / 3) % 1.0;
      final radius = 24 + (maxRadius - 24) * t;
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
