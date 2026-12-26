import 'dart:io';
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
        colorSchemeSeed: Colors.blue,
        useMaterial3: true,
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.blue,
        useMaterial3: true,
        brightness: Brightness.dark,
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

class _HomePageState extends State<HomePage> {
  static const _apkChannel = MethodChannel('com.saree.share/apk');

  int _tabIndex = 0;
  List<InstalledApp> _apps = [];
  bool _loadingApps = false;

  HttpServer? _server;
  bool _serverRunning = false;
  String _roomPassword = '';
  final TextEditingController _targetIpController =
      TextEditingController(text: 'http://192.168.1.10:8080');
  final TextEditingController _passwordController = TextEditingController();
  final List<String> _logs = [];

  @override
  void initState() {
    super.initState();
    _loadInstalledApps();
  }

  @override
  void dispose() {
    _server?.close(force: true);
    _targetIpController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _addLog(String msg) {
    setState(() {
      _logs.insert(0, msg);
    });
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
      _addLog('تعذّر قراءة التطبيقات: ${e.message}');
    } finally {
      setState(() => _loadingApps = false);
    }
  }

  Future<void> _sendFilePath(String path, String displayName) async {
    final file = File(path);
    if (!await file.exists()) {
      _addLog('الملف غير موجود: $displayName');
      return;
    }

    final url = Uri.parse('${_targetIpController.text.trim()}/upload');
    try {
      final request = http.MultipartRequest('POST', url)
        ..headers['x-file-name'] = Uri.encodeComponent(displayName);
      if (_roomPassword.isNotEmpty) {
        request.headers['x-room-password'] = _roomPassword;
      }
      request.files.add(await http.MultipartFile.fromPath('file', path));
      final streamed = await request.send();

      if (streamed.statusCode == 200) {
        _addLog('✅ تم إرسال $displayName بنجاح');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تم إرسال $displayName بنجاح')),
          );
        }
      } else {
        _addLog('⚠️ فشل الإرسال (${streamed.statusCode}) - تحقق من كلمة السر');
      }
    } catch (e) {
      _addLog('❌ خطأ في الاتصال: $e');
    }
  }

  Future<void> _pickAndSendFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null) return;
    for (final f in result.files) {
      if (f.path != null) {
        await _sendFilePath(f.path!, f.name);
      }
    }
  }

  Future<void> _toggleReceiveServer() async {
    if (_serverRunning) {
      await _server?.close(force: true);
      setState(() {
        _server = null;
        _serverRunning = false;
      });
      _addLog('تم إيقاف وضع الاستقبال');
      return;
    }

    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
      setState(() {
        _server = server;
        _serverRunning = true;
      });
      _addLog('📥 وضع الاستقبال يعمل على المنفذ 8080');

      server.listen((HttpRequest req) async {
        if (req.method == 'POST' && req.uri.path == '/upload') {
          if (_roomPassword.isNotEmpty &&
              req.headers.value('x-room-password') != _roomPassword) {
            req.response
              ..statusCode = HttpStatus.unauthorized
              ..write('Invalid room password')
              ..close();
            _addLog('🔒 تم رفض اتصال بكلمة سر خاطئة');
            return;
          }

          final rawName = req.headers.value('x-file-name') ??
              'file_${DateTime.now().millisecondsSinceEpoch}';
          final fileName = Uri.decodeComponent(rawName);
          final dir = await getApplicationDocumentsDirectory();
          final outFile = File('${dir.path}/$fileName');
          final sink = outFile.openWrite();
          await sink.addStream(req);
          await sink.flush();
          await sink.close();

          req.response
            ..statusCode = HttpStatus.ok
            ..write('OK')
            ..close();
          _addLog('📥 تم استقبال وحفظ: $fileName');
        } else {
          req.response
            ..statusCode = HttpStatus.ok
            ..write('Saree Share Server Ready')
            ..close();
        }
      });
    } catch (e) {
      _addLog('تعذر تشغيل السيرفر: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildSendTab(),
      _buildAppsTab(),
      _buildReceiveTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('⚡ سريع | Saree'),
        actions: [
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
          NavigationDestination(icon: Icon(Icons.upload_file), label: 'إرسال'),
          NavigationDestination(icon: Icon(Icons.android), label: 'التطبيقات APK'),
          NavigationDestination(icon: Icon(Icons.download), label: 'استقبال'),
        ],
      ),
    );
  }

  Widget _buildSendTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _targetIpController,
          decoration: const InputDecoration(
            labelText: 'عنوان الجهاز المستقبِل (IP)',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.wifi),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _pickAndSendFiles,
          icon: const Icon(Icons.send),
          label: const Text('اختيار وإرسال ملفات'),
        ),
        const SizedBox(height: 20),
        const Text('سجل العمليات:', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        ..._logs.map((l) => Card(child: ListTile(title: Text(l)))),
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
        padding: const EdgeInsets.all(12),
        itemCount: _apps.length,
        itemBuilder: (context, i) {
          final app = _apps[i];
          return Card(
            child: ListTile(
              leading: const CircleAvatar(child: Icon(Icons.android)),
              title: Text(app.name),
              subtitle: Text('${app.packageName} • ${app.sizeLabel}'),
              trailing: FilledButton(
                onPressed: () =>
                    _sendFilePath(app.apkPath, '${app.name}.apk'),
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
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Icon(
                  _serverRunning ? Icons.wifi_tethering : Icons.wifi_off,
                  size: 48,
                  color: _serverRunning ? Colors.green : Colors.grey,
                ),
                const SizedBox(height: 8),
                Text(
                  _serverRunning
                      ? 'جاهز للاستقبال على المنفذ 8080'
                      : 'وضع الاستقبال متوقف',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _toggleReceiveServer,
                  icon: Icon(_serverRunning ? Icons.stop : Icons.play_arrow),
                  label: Text(_serverRunning ? 'إيقاف الاستقبال' : 'تشغيل الاستقبال'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('🔒 غرفة خاصة بكلمة سر',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                TextField(
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'كلمة سر الغرفة (اختياري)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () {
                    setState(() {
                      _roomPassword = _passwordController.text.trim();
                    });
                    _addLog(_roomPassword.isEmpty
                        ? 'تم إلغاء كلمة سر الغرفة'
                        : '🔒 تم تفعيل كلمة سر الغرفة');
                  },
                  child: const Text('حفظ كلمة السر'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
