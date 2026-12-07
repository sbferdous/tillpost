// v2 settings: every option comes from the shop server (tillpost.api.app_config), is changed on a settings screen,
// and is kept on the device for offline use. Code reads values here; it never carries its own copy of an option.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/foundation.dart';
import 'app_home.dart';

class AppConfig extends ChangeNotifier {
  static AppConfig? _instance;
  static AppConfig get instance => _instance ??= AppConfig();
  static void setInstance(AppConfig c) => _instance = c;

  /// Only for the very first start with no server answer yet; the server's SCHEMA defaults win after that.
  /// shortcut: mirrors app_config.py defaults by hand; app_config_test fails if the keys drift (values are not compared).
  static const fallback = <String, Object>{
    'sales.payment_modes': ['Cash', 'Card', 'bKash', 'Nagad'],
    'phone.menu': ['counter', 'sales', 'suppliers', 'products', 'money', 'reports', 'settings'],
    'products.fabrics': ['Jamdani', 'Muslin', 'Katan', 'Half Silk', 'Silk', 'Cotton', 'Tant', 'Lawn', 'Linen', 'Georgette',
      'Chiffon', 'Khadi', 'Banarasi', 'Tissue', 'Organza', 'Net', 'Velvet'],
    'products.title_pattern': '{fabric} {category}',
    'products.subtitle_pattern': '{design}',
    'phone.lock_minutes': 5,
    'offline.catalog_refresh_hours': 12,
    'offline.lookup_timeout_seconds': 6,
    'offline.sold_memory_days': 3,
  };

  final File? _customFile;
  AppConfig({File? file}) : _customFile = file;

  Map<String, dynamic> _answer = {}; // the whole get_app_config answer: schema, values, payment_accounts/types
  DateTime? fetchedAt;

  List<Map<String, dynamic>> get schema => [for (final s in (_answer['schema'] as List? ?? [])) Map<String, dynamic>.from(s as Map)];
  Map<String, dynamic> get values => Map<String, dynamic>.from((_answer['values'] as Map?) ?? {});
  Map<String, String> get paymentAccounts => Map<String, String>.from((_answer['payment_accounts'] as Map?) ?? {});
  String get updated => _answer['updated']?.toString() ?? '';

  Object? _raw(String key) => values[key] ?? fallback[key];
  int intOf(String key) => (_raw(key) as num?)?.toInt() ?? 0;
  bool boolOf(String key) => _raw(key) == true;
  String textOf(String key) => _raw(key)?.toString() ?? '';
  List<String> listOf(String key) => [for (final v in (_raw(key) as List? ?? const [])) v.toString()];

  // ---- typed helpers for the code that uses them
  Duration get lockAfter => Duration(minutes: intOf('phone.lock_minutes'));
  Duration get catalogRefresh => Duration(hours: intOf('offline.catalog_refresh_hours'));
  Duration get lookupTimeout => Duration(seconds: intOf('offline.lookup_timeout_seconds'));
  Duration get soldMemory => Duration(days: intOf('offline.sold_memory_days'));
  List<String> get paymentModes => listOf('sales.payment_modes');
  List<String> get fabrics => listOf('products.fabrics');

  /// Same rule as the server's product_titles.render: fill the pattern, an empty blank takes its space with it.
  static String renderTitle(String pattern, {String fabric = '', String category = '', String design = ''}) => pattern
      .replaceAll('{fabric}', fabric)
      .replaceAll('{category}', category)
      .replaceAll('{design}', design)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^[\s·,\-–|/]+|[\s·,\-–|/]+$'), '');
  String titleFor({String fabric = '', String category = '', String design = ''}) =>
      renderTitle(textOf('products.title_pattern'), fabric: fabric, category: category, design: design);
  String subtitleFor({String fabric = '', String category = '', String design = ''}) =>
      renderTitle(textOf('products.subtitle_pattern'), fabric: fabric, category: category, design: design);

  /// ERPNext's Mode of Payment type: change and the drawer count apply only to "Cash" types.
  /// Before the first server answer, a mode named "Cash" is the cash one (ERPNext's own default name).
  bool isCashMode(String mode) {
    final types = (_answer['payment_types'] as Map?) ?? const {};
    return types.containsKey(mode) ? types[mode] == 'Cash' : mode == 'Cash';
  }

  /// This phone's light/dark choice: 'light', 'dark' or '' (= same as the phone's system). Kept on the device only.
  String get deviceTheme => _device['theme']?.toString() ?? '';
  set deviceTheme(String v) => _setDevice('theme', v);

  /// Colours this phone used last, newest first (owner, 6 Dec 2026: a new colour must stay in the suggestions).
  List<String> get recentColours => [for (final c in (_device['recent_colours'] as List? ?? const [])) '$c'];
  void useColours(Iterable<String> used) {
    final add = [for (final c in used) if (c.trim().isNotEmpty) c];
    if (add.isEmpty) return;
    final low = {for (final c in add) c.toLowerCase()};
    _setDevice('recent_colours', [...add, ...recentColours.where((c) => !low.contains(c.toLowerCase()))].take(40).toList());
  }

  void _setDevice(String key, Object v) {
    _device = {..._device, key: v};
    try {
      _deviceFile().writeAsStringSync(jsonEncode(_device), flush: true);
    } catch (e) {
      debugPrint('[AppConfig] could not save device choice: $e');
    }
    notifyListeners();
  }

  ThemeMode get themeMode => switch (deviceTheme) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  Map<String, dynamic> _device = {};
  File _deviceFile() => File('${_file().parent.path}/device_prefs.json');

  File _file() {
    if (_customFile != null) return _customFile;
    final dir = Platform.isAndroid ? Directory.systemTemp.parent : Directory('$tillpostHome/.tillpost');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}/app_config.json');
  }

  /// Saved copy, read once at app start (sync file IO: async IO hangs under fake-async tests).
  void load() {
    try {
      final f = _file();
      if (f.existsSync()) _answer = Map<String, dynamic>.from(jsonDecode(f.readAsStringSync()) as Map);
      final d = _deviceFile();
      if (d.existsSync()) _device = Map<String, dynamic>.from(jsonDecode(d.readAsStringSync()) as Map);
    } catch (e) {
      debugPrint('[AppConfig] unreadable copy ignored: $e');
    }
  }

  /// Takes a get_app_config / save_app_config answer (raw Frappe shape or unwrapped) and keeps it.
  void apply(Map<String, dynamic> answer) {
    final body = answer['message'] is Map ? Map<String, dynamic>.from(answer['message'] as Map) : answer;
    if (body['success'] != true) throw StateError(body['error']?.toString() ?? 'Settings refused.');
    _answer = body['schema'] == null ? {..._answer, 'values': body['values']} : body; // a save answers values only
    fetchedAt = DateTime.now();
    try {
      final f = _file();
      final tmp = File('${f.path}.tmp')..writeAsStringSync(jsonEncode(_answer), flush: true);
      tmp.renameSync(f.path);
    } catch (e) {
      debugPrint('[AppConfig] could not save copy: $e'); // still applied for this run
    }
    notifyListeners();
  }
}
