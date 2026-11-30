import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../utils/utils.dart';
import 'incoming_model.dart';

/// One ADB UI at a time: a second launch with files hands them to the running app over a
/// loopback socket and exits. See spec/features/context-menu.md "Handoff".
class Handoff {
  Handoff._();

  static ServerSocket? _server;

  /// Tests: use this folder instead of the app support folder.
  @visibleForTesting
  static Directory? directoryOverride;

  /// Tests: stop listening.
  @visibleForTesting
  static Future<void> close() async {
    await _server?.close();
    _server = null;
  }

  static Future<File> _file() async {
    final dir = directoryOverride ?? await getApplicationSupportDirectory();
    return File(p.join(dir.absolute.path, 'handoff.json'));
  }

  /// Sends [requests] to a running ADB UI. True when one answered (this process should exit),
  /// also when it refused them (e.g. the files are gone): starting a second app then would
  /// take over `handoff.json` from the running one.
  static Future<bool> sendToRunning(List<IncomingRequest> requests) async {
    if (requests.isEmpty) return false;
    try {
      final file = await _file();
      if (!file.existsSync()) return false;
      final info = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      final port = info['port'];
      final token = info['token'];
      if (port is! int || token is! String) return false;
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(milliseconds: 300));
      try {
        for (final r in requests) {
          socket.writeln(encodeHandoffMessage(token, r));
        }
        await socket.flush();
        final reply = await socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 2));
        final answer = reply.trim();
        return answer == 'ok' || answer == 'no';
      } finally {
        socket.destroy();
      }
    } on Object {
      // Nothing running (stale file), or it didn't answer: this process becomes the app.
      return false;
    }
  }

  /// Starts listening for later launches; [onRequest] gets each valid request.
  static Future<void> listen(void Function(IncomingRequest request) onRequest) async {
    if (_server != null) return;
    try {
      final token = _randomToken();
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      final file = await _file();
      file.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode({'port': server.port, 'token': token, 'pid': pid}));
      if (!Platform.isWindows) await Process.run('chmod', ['600', file.path]);
      server.listen((socket) {
        var answered = false;
        socket.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen(
          (line) {
            final request = decodeHandoffMessage(line, token, exists: _exists);
            if (request != null) onRequest(request);
            if (!answered) {
              answered = true;
              socket.writeln(request == null ? 'no' : 'ok');
            }
          },
          onError: (_) => socket.destroy(),
          onDone: socket.destroy,
          cancelOnError: true,
        );
      });
    } on Object catch (e, s) {
      LogFile.instance.dispath('[handoff] could not listen', error: e, stackTrace: s);
    }
  }

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

  static String _randomToken() {
    final r = Random.secure();
    return List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}

/// One line of the handoff protocol. Pure.
String encodeHandoffMessage(String token, IncomingRequest request) =>
    jsonEncode({'token': token, ...request.toJson()});

/// Parses one line; null when the token is wrong or nothing usable is in it. Only absolute
/// paths that exist are kept. Pure apart from [exists].
IncomingRequest? decodeHandoffMessage(String line, String token, {required bool Function(String) exists}) {
  try {
    final json = jsonDecode(line);
    if (json is! Map || json['token'] != token) return null;
    final action = IncomingAction.byNameOrNull(json['action'] as String?);
    final paths = json['paths'];
    if (action == null || paths is! List) return null;
    final kept = [
      for (final path in paths)
        if (path is String && p.isAbsolute(path) && exists(path)) path,
    ];
    return kept.isEmpty ? null : IncomingRequest(action, kept);
  } on Object {
    return null;
  }
}
