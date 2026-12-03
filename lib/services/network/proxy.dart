import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/utils/ext.dart';

String? _cachedProxy;

DateTime? _cachedProxyTime;

Future<String?> getProxy() async {
  if (_cachedProxyTime != null &&
      DateTime.now().difference(_cachedProxyTime!).inSeconds < 1) {
    return _cachedProxy;
  }
  String? proxy = await _getProxy();
  _cachedProxy = proxy;
  _cachedProxyTime = DateTime.now();
  return proxy;
}

Future<String?> _getProxy() async {
  final configuredProxy = appdata.settings['proxy'];
  if (configuredProxy is! String ||
      configuredProxy.removeAllBlank == "direct") {
    return null;
  }
  if (configuredProxy != "system") {
    return configuredProxy.trim().isEmpty ? null : configuredProxy;
  }

  String res;
  if (!App.isLinux) {
    const channel = MethodChannel("venera/method_channel");
    try {
      res = await channel.invokeMethod("getProxy");
    } catch (e) {
      return null;
    }
  } else {
    res = "No Proxy";
  }
  if (res == "No Proxy") return null;

  final candidates = res.split(';').map((value) => value.trim()).toList();
  final preferred = candidates.firstWhere(
    (value) => value.toLowerCase().startsWith('https='),
    orElse: () => candidates.firstWhere(
      (value) => value.toLowerCase().startsWith('http='),
      orElse: () => candidates.first,
    ),
  );
  var address = preferred;
  final equalsIndex = address.indexOf('=');
  if (equalsIndex >= 0) address = address.substring(equalsIndex + 1).trim();
  if (address.toUpperCase().startsWith('PROXY ')) {
    address = address.substring(6).trim();
  }
  final uri = Uri.tryParse(
    address.contains('://') ? address : 'http://$address',
  );
  if (uri == null ||
      !const {
        'http',
        'https',
        'socks',
        'socks4',
        'socks5',
      }.contains(uri.scheme) ||
      uri.host.isEmpty ||
      !uri.hasPort) {
    return null;
  }
  final int port;
  try {
    port = uri.port;
  } on FormatException {
    return null;
  }
  if (port < 1 || port > 65535) return null;
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return '$host:$port';
}
