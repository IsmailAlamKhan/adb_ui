import 'package:flutter/foundation.dart';

/// What the file manager asked for. See spec/features/context-menu.md.
enum IncomingAction {
  install,
  send,

  /// Open With / Dock drop: `.apk` files install, everything else is sent.
  open;

  static IncomingAction? byNameOrNull(String? name) =>
      IncomingAction.values.where((a) => a.name == name).firstOrNull;
}

@immutable
class IncomingRequest {
  const IncomingRequest(this.action, this.paths);
  final IncomingAction action;
  final List<String> paths;

  bool get isEmpty => paths.isEmpty;

  /// An `open` request split into what it means: APKs to install, the rest to send.
  List<IncomingRequest> resolve() {
    if (action != IncomingAction.open) return [this];
    final apks = paths.where(isApk).toList();
    final others = paths.where((p) => !isApk(p)).toList();
    return [
      if (apks.isNotEmpty) IncomingRequest(IncomingAction.install, apks),
      if (others.isNotEmpty) IncomingRequest(IncomingAction.send, others),
    ];
  }

  Map<String, Object?> toJson() => {'action': action.name, 'paths': paths};

  @override
  bool operator ==(Object other) =>
      other is IncomingRequest && other.action == action && listEquals(other.paths, paths);

  @override
  int get hashCode => Object.hash(action, Object.hashAll(paths));

  @override
  String toString() => 'IncomingRequest(${action.name}, $paths)';
}

bool isApk(String path) => path.toLowerCase().endsWith('.apk');

/// Reads the app's command line: `--install <paths>`, `--send <paths>`, or bare paths (Open
/// With, Dock drop). Unknown flags (e.g. macOS `-psn_…`) are skipped. Pure.
List<IncomingRequest> parseIncomingArguments(List<String> args) {
  final out = <IncomingAction, List<String>>{};
  var current = IncomingAction.open;
  for (final arg in args) {
    if (arg == '--install') {
      current = IncomingAction.install;
    } else if (arg == '--send') {
      current = IncomingAction.send;
    } else if (arg.startsWith('-')) {
      continue;
    } else if (arg.trim().isNotEmpty) {
      out.putIfAbsent(current, () => []).add(arg);
    }
  }
  return [
    for (final a in IncomingAction.values)
      if (out[a] != null) IncomingRequest(a, out[a]!),
  ];
}

/// Merges requests with the same action, keeping the first-seen order of paths and dropping
/// duplicates. Pure.
List<IncomingRequest> mergeIncoming(List<IncomingRequest> requests) {
  final out = <IncomingAction, List<String>>{};
  for (final r in requests) {
    final list = out.putIfAbsent(r.action, () => []);
    for (final p in r.paths) {
      if (!list.contains(p)) list.add(p);
    }
  }
  return [
    for (final e in out.entries)
      if (e.value.isNotEmpty) IncomingRequest(e.key, e.value),
  ];
}

/// "app.apk" or "3 files" / "3 APKs".
String describePaths(List<String> paths, {String noun = 'files'}) {
  if (paths.length == 1) {
    final p = paths.single.replaceAll('\\', '/');
    final name = p.endsWith('/') ? p.substring(0, p.length - 1) : p;
    return name.substring(name.lastIndexOf('/') + 1);
  }
  return '${paths.length} $noun';
}
