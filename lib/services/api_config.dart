import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Centrální konfigurace adres API pro lokální vývoj i běh v Dockeru.
class ApiConfig {
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static String? _resolvedBaseUrl;

  static String? get resolvedBaseUrl => _resolvedBaseUrl;

  static void setResolvedBaseUrl(String baseUrl) {
    final normalized = _normalize(baseUrl);
    if (normalized.isNotEmpty) {
      _resolvedBaseUrl = normalized;
    }
  }

  static String _normalize(String url) {
    var trimmed = url.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  /// Seznam základních adres backendu podle priority prostředí.
  static List<String> get baseCandidates {
    if (_envBaseUrl.isNotEmpty) {
      return [_normalize(_envBaseUrl)];
    }

    final List<String> candidates = [];

    // Ve webové verzi v Dockeru běží API na stejné doméně a portu přes Nginx proxy.
    if (kIsWeb) {
      final origin = _normalize(Uri.base.origin);
      if (origin.startsWith('http')) {
        candidates.add(origin);
      }
    }

    for (final fallback in const [
      'http://localhost:8080',
      'http://localhost:5000',
      'http://100.118.214.116:5000',
      'http://192.168.68.128:5000',
    ]) {
      if (!candidates.contains(fallback)) {
        candidates.add(fallback);
      }
    }

    return candidates;
  }

  /// Rychlé lokální / same-origin adresy pro inicializaci a nastavení bez blokování sítě.
  static List<String> get fastConfigCandidates {
    if (_envBaseUrl.isNotEmpty) {
      return [_normalize(_envBaseUrl)];
    }
    if (_resolvedBaseUrl != null) {
      return [_resolvedBaseUrl!];
    }

    final List<String> candidates = [];
    if (kIsWeb) {
      final origin = _normalize(Uri.base.origin);
      if (origin.startsWith('http')) {
        candidates.add(origin);
      }
    }
    for (final local in const ['http://localhost:8080', 'http://localhost:5000']) {
      if (!candidates.contains(local)) {
        candidates.add(local);
      }
    }
    return candidates;
  }

  /// Preferovaná základní adresa pro služby nastavení a autentizace.
  static String get primaryBaseUrl {
    if (_resolvedBaseUrl != null) {
      return _resolvedBaseUrl!;
    }
    return baseCandidates.first;
  }

  /// Provede GET na první dostupný konfigurační endpoint a zapamatuje si funkční adresu.
  static Future<http.Response?> getFromBackend(
    String path, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    for (final base in fastConfigCandidates) {
      try {
        final uri = Uri.parse('$base$path');
        final resp = await http.get(uri).timeout(timeout);
        if (resp.statusCode == 200) {
          final contentType = resp.headers['content-type'] ?? '';
          if (contentType.contains('application/json') || resp.body.trimLeft().startsWith('{') || resp.body.trimLeft().startsWith('[')) {
            setResolvedBaseUrl(base);
            return resp;
          }
        }
      } catch (_) {}
    }
    return null;
  }

  /// Provede POST na první dostupný konfigurační endpoint a zapamatuje si funkční adresu.
  static Future<http.Response?> postToBackend(
    String path, {
    Map<String, String>? headers,
    Object? body,
    Duration timeout = const Duration(seconds: 3),
    bool acceptUnauthorized = false,
  }) async {
    for (final base in fastConfigCandidates) {
      try {
        final uri = Uri.parse('$base$path');
        final resp = await http.post(uri, headers: headers, body: body).timeout(timeout);
        if (resp.statusCode == 200 || (acceptUnauthorized && resp.statusCode == 401)) {
          final contentType = resp.headers['content-type'] ?? '';
          if (contentType.contains('application/json') || resp.body.trimLeft().startsWith('{')) {
            setResolvedBaseUrl(base);
            return resp;
          }
        }
      } catch (_) {}
    }
    return null;
  }
}
