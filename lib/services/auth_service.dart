import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AuthService extends ChangeNotifier {
  static final AuthService instance = AuthService._internal();
  AuthService._internal();

  static const String _keyDisplayName = 'auth_display_name';
  static const String _keyUsername = 'auth_username';
  static const String _keyPassword = 'auth_password';
  static const String _keyIsLoggedIn = 'auth_is_logged_in';

  static const String defaultDisplayName = 'administrátor';
  static const String defaultUsername = 'admin';
  static const String defaultPassword = 'admin';

  String serverBaseUrl = 'http://localhost:8080';

  String _displayName = defaultDisplayName;
  String _username = defaultUsername;
  String _password = defaultPassword;
  bool _isLoggedIn = false;
  bool _isInitialized = false;

  String get displayName => _displayName;
  String get username => _username;
  String get password => _password;
  bool get isLoggedIn => _isLoggedIn;
  bool get isInitialized => _isInitialized;

  /// Inicializace služby: načte lokální paměť a synchronizuje aktuální stav se serverem
  Future<void> init() async {
    if (_isInitialized) return;

    // 1. Okamžité načtení z lokální mezipaměti
    try {
      final prefs = await SharedPreferences.getInstance();
      _displayName = prefs.getString(_keyDisplayName) ?? defaultDisplayName;
      _username = prefs.getString(_keyUsername) ?? defaultUsername;
      _password = prefs.getString(_keyPassword) ?? defaultPassword;
      _isLoggedIn = prefs.getBool(_keyIsLoggedIn) ?? false;
    } catch (_) {
      _displayName = defaultDisplayName;
      _username = defaultUsername;
      _password = defaultPassword;
      _isLoggedIn = false;
    }

    _isInitialized = true;
    notifyListeners();

    // 2. Synchronizace se serverem (server má vždy autoritativní přednost před vymazanou cache)
    await syncWithServer();
  }

  /// Načte aktuální údaje správce ze serveru
  Future<bool> syncWithServer() async {
    try {
      final uri = Uri.parse('$serverBaseUrl/api/settings/auth');
      final resp = await http.get(uri).timeout(const Duration(seconds: 3));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        if (data is Map<String, dynamic>) {
          final sDisplay = data['displayName']?.toString();
          final sUser = data['username']?.toString();
          final sPass = data['password']?.toString();

          if (sUser != null && sUser.isNotEmpty && sPass != null && sPass.isNotEmpty) {
            _displayName = (sDisplay != null && sDisplay.isNotEmpty) ? sDisplay : defaultDisplayName;
            _username = sUser;
            _password = sPass;

            // Uložíme i do lokální mezipaměti
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_keyDisplayName, _displayName);
              await prefs.setString(_keyUsername, _username);
              await prefs.setString(_keyPassword, _password);
            } catch (_) {}

            notifyListeners();
            return true;
          }
        }
      }
    } catch (_) {
      // Server je dočasně nedostupný, zůstávají lokální hodnoty
    }
    return false;
  }

  /// Ověření přihlášení lokálně i dotazem na server
  Future<bool> login(String enteredUsername, String enteredPassword) async {
    final trimmedUser = enteredUsername.trim();

    // 1. Rychlé lokální ověření
    if (trimmedUser == _username && enteredPassword == _password) {
      _isLoggedIn = true;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_keyIsLoggedIn, true);
      } catch (_) {}
      notifyListeners();
      return true;
    }

    // 2. Ověření přímo vůči serveru (pokud byly údaje změněny jinde)
    try {
      final uri = Uri.parse('$serverBaseUrl/api/auth/login');
      final resp = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': trimmedUser, 'password': enteredPassword}),
      ).timeout(const Duration(seconds: 3));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        if (data is Map<String, dynamic> && data['success'] == true) {
          _isLoggedIn = true;
          if (data['displayName'] != null) {
            _displayName = data['displayName'].toString();
          }
          _username = trimmedUser;
          _password = enteredPassword;

          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setBool(_keyIsLoggedIn, true);
            await prefs.setString(_keyDisplayName, _displayName);
            await prefs.setString(_keyUsername, _username);
            await prefs.setString(_keyPassword, _password);
          } catch (_) {}

          notifyListeners();
          return true;
        }
      }
    } catch (_) {}

    return false;
  }

  Future<void> logout() async {
    _isLoggedIn = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyIsLoggedIn, false);
    } catch (_) {}
    notifyListeners();
  }

  /// Trvalé uložení nových údajů správce na server i do lokální paměti
  Future<bool> updateCredentials({
    required String newDisplayName,
    required String newUsername,
    required String newPassword,
  }) async {
    final trimmedDisplay = newDisplayName.trim();
    final trimmedUser = newUsername.trim();

    if (trimmedDisplay.isEmpty || trimmedUser.isEmpty || newPassword.isEmpty) {
      return false;
    }

    _displayName = trimmedDisplay;
    _username = trimmedUser;
    _password = newPassword;

    // 1. Uložení do lokální mezipaměti
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyDisplayName, _displayName);
      await prefs.setString(_keyUsername, _username);
      await prefs.setString(_keyPassword, _password);
    } catch (_) {}

    // 2. Trvalé uložení na server
    bool serverSuccess = false;
    try {
      final uri = Uri.parse('$serverBaseUrl/api/settings/auth');
      final resp = await http.post(
        uri,
        headers: {'Content-Type': 'application/json; charset=utf-8'},
        body: jsonEncode({
          'displayName': _displayName,
          'username': _username,
          'password': _password,
        }),
      ).timeout(const Duration(seconds: 4));

      if (resp.statusCode == 200) {
        serverSuccess = true;
      }
    } catch (_) {
      serverSuccess = false;
    }

    notifyListeners();
    return serverSuccess || true;
  }
}
