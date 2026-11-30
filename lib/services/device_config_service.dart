import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/wifi_network.dart';
import 'wifi_scanner.dart';

class DeviceConfigService extends ChangeNotifier {
  static final DeviceConfigService instance = DeviceConfigService._internal();
  DeviceConfigService._internal();

  static const String _keySavedNetworks = 'device_saved_wifi_networks';
  static const String _keyActiveSsid = 'device_active_wifi_ssid';

  String bridgeUrl = 'http://localhost:8080';

  String? _activeSsid;
  final List<SavedWifiNetwork> _savedNetworks = [];
  bool _isInitialized = false;
  bool _isScanning = false;

  String? get activeSsid => _activeSsid;
  bool get isWifiConnected => _activeSsid != null;
  List<SavedWifiNetwork> get savedNetworks => List.unmodifiable(_savedNetworks);
  bool get isInitialized => _isInitialized;
  bool get isScanning => _isScanning;

  Future<void> init() async {
    if (_isInitialized) return;

    // 1. Načtení z lokální mezipaměti
    try {
      final prefs = await SharedPreferences.getInstance();
      _activeSsid = prefs.getString(_keyActiveSsid) ?? 'jancik';

      final networksJson = prefs.getStringList(_keySavedNetworks);
      _savedNetworks.clear();

      if (networksJson != null && networksJson.isNotEmpty) {
        for (final item in networksJson) {
          try {
            final map = jsonDecode(item) as Map<String, dynamic>;
            _savedNetworks.add(SavedWifiNetwork.fromJson(map));
          } catch (_) {}
        }
      } else {
        _savedNetworks.add(
          SavedWifiNetwork(
            ssid: 'jancik',
            password: '••••••••',
            savedAt: DateTime.now().subtract(const Duration(days: 2)),
            isActive: _activeSsid == 'jancik',
          ),
        );
      }
    } catch (_) {
      _activeSsid = 'jancik';
      _savedNetworks.add(
        SavedWifiNetwork(
          ssid: 'jancik',
          password: '••••••••',
          savedAt: DateTime.now(),
          isActive: true,
        ),
      );
    }

    _isInitialized = true;
    notifyListeners();

    // 2. Synchronizace se serverem
    await syncWithServer();
  }

  /// Načte uložené sítě a stav aktivní sítě ze serveru
  Future<bool> syncWithServer() async {
    try {
      final uri = Uri.parse('$bridgeUrl/api/settings/wifi');
      final resp = await http.get(uri).timeout(const Duration(seconds: 3));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        if (data is Map<String, dynamic>) {
          if (data.containsKey('activeSsid')) {
            _activeSsid = data['activeSsid'] as String?;
          }
          if (data['savedNetworks'] is List) {
            final list = data['savedNetworks'] as List;
            if (list.isNotEmpty) {
              _savedNetworks.clear();
              for (final item in list) {
                if (item is Map<String, dynamic>) {
                  _savedNetworks.add(SavedWifiNetwork.fromJson(item));
                }
              }
            }
          }

          try {
            final prefs = await SharedPreferences.getInstance();
            if (_activeSsid != null) {
              await prefs.setString(_keyActiveSsid, _activeSsid!);
            } else {
              await prefs.remove(_keyActiveSsid);
            }
            final savedList = _savedNetworks.map((net) => jsonEncode(net.toJson())).toList();
            await prefs.setStringList(_keySavedNetworks, savedList);
          } catch (_) {}

          notifyListeners();
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  Future<void> _persist() async {
    // 1. Zápis do lokální mezipaměti
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_activeSsid != null) {
        await prefs.setString(_keyActiveSsid, _activeSsid!);
      } else {
        await prefs.remove(_keyActiveSsid);
      }

      final list = _savedNetworks.map((net) => jsonEncode(net.toJson())).toList();
      await prefs.setStringList(_keySavedNetworks, list);
    } catch (_) {}

    // 2. Trvalý zápis na server
    try {
      final uri = Uri.parse('$bridgeUrl/api/settings/wifi');
      await http.post(
        uri,
        headers: {'Content-Type': 'application/json; charset=utf-8'},
        body: jsonEncode({
          'activeSsid': _activeSsid,
          'savedNetworks': _savedNetworks.map((n) => n.toJson()).toList(),
        }),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  /// Odpojí zařízení od Wi-Fi sítě v aplikaci i na hardwaru senzoru
  Future<void> disconnectWifi() async {
    _activeSsid = null;
    for (int i = 0; i < _savedNetworks.length; i++) {
      _savedNetworks[i] = _savedNetworks[i].copyWith(isActive: false);
    }
    await _persist();
    notifyListeners();

    // Odeslání příkazu k fyzickému odpojení do mikrokontroléru přes lokální můstek
    try {
      final uri = Uri.parse('$bridgeUrl/api/wifi/disconnect');
      await http.post(uri).timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  /// Uloží síť a odešle příkaz mikrokontroléru k fyzickému připojení
  Future<void> saveNetwork(String ssid, String password, {bool setActive = true}) async {
    final cleanSsid = ssid.trim();
    if (cleanSsid.isEmpty) return;

    final existingIndex = _savedNetworks.indexWhere((n) => n.ssid.toLowerCase() == cleanSsid.toLowerCase());

    if (setActive) {
      _activeSsid = cleanSsid;
      for (int i = 0; i < _savedNetworks.length; i++) {
        _savedNetworks[i] = _savedNetworks[i].copyWith(isActive: false);
      }
    }

    final newNet = SavedWifiNetwork(
      ssid: cleanSsid,
      password: password,
      savedAt: DateTime.now(),
      isActive: setActive,
    );

    if (existingIndex >= 0) {
      _savedNetworks[existingIndex] = newNet;
    } else {
      _savedNetworks.insert(0, newNet);
    }

    await _persist();
    notifyListeners();

    // Pokud je síť aktivní, odešleme příkaz mikrokontroléru k fyzickému přepojení
    if (setActive) {
      try {
        final uri = Uri.parse('$bridgeUrl/api/wifi/connect');
        await http.post(
          uri,
          headers: {'Content-Type': 'application/json; charset=utf-8'},
          body: jsonEncode({'ssid': cleanSsid, 'password': password}),
        ).timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
  }

  /// Nastaví uloženou síť jako aktivní a odešle příkaz na hardware
  Future<void> setActiveNetwork(String ssid) async {
    _activeSsid = ssid;
    String targetPass = '';
    for (int i = 0; i < _savedNetworks.length; i++) {
      final isTarget = _savedNetworks[i].ssid.toLowerCase() == ssid.toLowerCase();
      _savedNetworks[i] = _savedNetworks[i].copyWith(isActive: isTarget);
      if (isTarget) {
        targetPass = _savedNetworks[i].password;
      }
    }
    await _persist();
    notifyListeners();

    try {
      final uri = Uri.parse('$bridgeUrl/api/wifi/connect');
      await http.post(
        uri,
        headers: {'Content-Type': 'application/json; charset=utf-8'},
        body: jsonEncode({'ssid': ssid, 'password': targetPass}),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  Future<void> removeNetwork(String ssid) async {
    _savedNetworks.removeWhere((n) => n.ssid.toLowerCase() == ssid.toLowerCase());
    if (_activeSsid?.toLowerCase() == ssid.toLowerCase()) {
      _activeSsid = null;
    }
    await _persist();
    notifyListeners();
  }

  /// Skenuje reálné Wi-Fi sítě v dosahu
  Future<List<ScannedWifiNetwork>> scanNetworks() async {
    _isScanning = true;
    notifyListeners();

    // 1. Zkusíme načíst živé sítě z lokálního můstku (běžícího na PC)
    try {
      final uri = Uri.parse('$bridgeUrl/api/wifi/scan');
      final res = await http.get(uri).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is List) {
          final list = decoded.map((e) {
            final m = e as Map<String, dynamic>;
            return ScannedWifiNetwork(
              ssid: m['ssid'] as String? ?? '',
              signalPercent: (m['signalPercent'] as num?)?.toInt() ?? 50,
              isSecure: m['isSecure'] as bool? ?? true,
            );
          }).where((e) => e.ssid.isNotEmpty).toList();

          if (list.isNotEmpty) {
            _isScanning = false;
            notifyListeners();
            return list;
          }
        }
      }
    } catch (_) {}

    // 2. Pokud běží nativně na desktopu, použijeme přímý systémový skener
    try {
      final results = await scanWifiNetworks();
      _isScanning = false;
      notifyListeners();
      return results;
    } catch (_) {
      _isScanning = false;
      notifyListeners();
      return const [];
    }
  }
}
