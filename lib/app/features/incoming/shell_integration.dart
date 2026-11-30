import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../utils/utils.dart';
import '../setup/tool_paths.dart' show parseRegQueryValue;

/// Whether the file manager shows ADB UI's entries. See spec/features/context-menu.md.
enum ShellMenuStatus {
  added,
  notAdded,

  /// Added, but for an ADB UI at another path (a moved portable copy).
  outdated,

  /// macOS: Finder Quick Actions come with the app.
  builtIn,
  unsupported,
}

const installLabel = 'Install with ADB UI';
const sendLabel = 'Send to Android with ADB UI';

final shellIntegrationProvider = Provider<ShellIntegration>((ref) {
  final exe = Platform.resolvedExecutable;
  if (Platform.isWindows) return WindowsShellIntegration(exe);
  if (Platform.isLinux) return LinuxShellIntegration(exe, Platform.environment['HOME'] ?? '');
  if (Platform.isMacOS) return const _BuiltIn();
  return const _Unsupported();
});

abstract class ShellIntegration {
  Future<ShellMenuStatus> status();
  Future<void> add();
  Future<void> remove();
}

class _BuiltIn implements ShellIntegration {
  const _BuiltIn();
  @override
  Future<ShellMenuStatus> status() async => ShellMenuStatus.builtIn;
  @override
  Future<void> add() async {}
  @override
  Future<void> remove() async {}
}

class _Unsupported implements ShellIntegration {
  const _Unsupported();
  @override
  Future<ShellMenuStatus> status() async => ShellMenuStatus.unsupported;
  @override
  Future<void> add() async {}
  @override
  Future<void> remove() async {}
}

// ── Windows ──────────────────────────────────────────────────────────────────

/// One registry value: key, value name (null = default), data.
typedef RegValue = ({String key, String? name, String data});

const _classes = r'HKCU\Software\Classes';
const windowsInstallKey = '$_classes\\SystemFileAssociations\\.apk\\shell\\ADBUI.Install';
const windowsSendKeys = ['$_classes\\*\\shell\\ADBUI.Send', '$_classes\\Directory\\shell\\ADBUI.Send'];

/// The command Explorer runs for an entry. Pure.
String windowsCommand(String exe, String flag) => '"$exe" $flag "%1"';

/// Every registry value the menu needs. Pure.
List<RegValue> windowsMenuValues(String exe) {
  List<RegValue> entry(String key, String label, String flag) => [
        (key: key, name: 'MUIVerb', data: label),
        (key: key, name: 'Icon', data: '"$exe",0'),
        (key: key, name: 'MultiSelectModel', data: 'Player'),
        (key: '$key\\command', name: null, data: windowsCommand(exe, flag)),
      ];
  return [
    ...entry(windowsInstallKey, installLabel, '--install'),
    for (final k in windowsSendKeys) ...entry(k, sendLabel, '--send'),
  ];
}

/// `reg add` arguments for [v]. Pure.
List<String> regAddArguments(RegValue v) => [
      'add',
      v.key,
      if (v.name == null) '/ve' else ...['/v', v.name!],
      '/t',
      'REG_SZ',
      '/d',
      v.data,
      '/f',
    ];

class WindowsShellIntegration implements ShellIntegration {
  WindowsShellIntegration(this.exe);
  final String exe;

  @override
  Future<ShellMenuStatus> status() async {
    final r = await Process.run('reg', ['query', '$windowsInstallKey\\command', '/ve']);
    if (r.exitCode != 0) return ShellMenuStatus.notAdded;
    final value = parseRegQueryValue('${r.stdout}');
    if (value == null) return ShellMenuStatus.notAdded;
    return value == windowsCommand(exe, '--install') ? ShellMenuStatus.added : ShellMenuStatus.outdated;
  }

  @override
  Future<void> add() async {
    for (final v in windowsMenuValues(exe)) {
      final r = await Process.run('reg', regAddArguments(v));
      if (r.exitCode != 0) {
        throw AppException("Couldn't add the right-click menu: ${'${r.stderr}'.trim()}", '${r.exitCode}');
      }
    }
  }

  @override
  Future<void> remove() async {
    for (final key in [windowsInstallKey, ...windowsSendKeys]) {
      await Process.run('reg', ['delete', key, '/f']);
    }
  }
}

// ── Linux ────────────────────────────────────────────────────────────────────

/// Marks files ADB UI wrote, with the executable they point at.
const linuxMarker = '# Added by ADB UI for';

typedef LinuxMenuFile = ({String path, String content, bool executable});

/// Every file the menu needs, under [home]. Pure.
List<LinuxMenuFile> linuxMenuFiles(String exe, String home) {
  final share = p.join(home, '.local', 'share');
  final mark = '$linuxMarker $exe';
  String script(String flag) => '#!/bin/sh\n$mark\n'
      'IFS=\'\n\'\n'
      // Nautilus lists the selected local files, one per line.
      'exec "$exe" $flag \$NAUTILUS_SCRIPT_SELECTED_FILE_PATHS\n';
  String nemo(String label, String flag, String extensions) => '[Nemo Action]\n$mark\n'
      'Name=$label\nComment=$label\nExec="$exe" $flag %F\nSelection=notnone\nExtensions=$extensions\n';
  return [
    (path: p.join(share, 'nautilus', 'scripts', installLabel), content: script('--install'), executable: true),
    (path: p.join(share, 'nautilus', 'scripts', sendLabel), content: script('--send'), executable: true),
    (
      path: p.join(share, 'kio', 'servicemenus', 'adb-ui-install.desktop'),
      content: '[Desktop Entry]\n$mark\nType=Service\nMimeType=application/vnd.android.package-archive;\n'
          'Actions=install;\nX-KDE-Priority=TopLevel\n\n'
          '[Desktop Action install]\nName=$installLabel\nExec="$exe" --install %F\n',
      executable: true,
    ),
    (
      path: p.join(share, 'kio', 'servicemenus', 'adb-ui-send.desktop'),
      content: '[Desktop Entry]\n$mark\nType=Service\nMimeType=all/allfiles;inode/directory;\n'
          'Actions=send;\n\n'
          '[Desktop Action send]\nName=$sendLabel\nExec="$exe" --send %F\n',
      executable: true,
    ),
    (path: p.join(share, 'nemo', 'actions', 'adb-ui-install.nemo_action'), content: nemo(installLabel, '--install', 'apk;'), executable: false),
    (path: p.join(share, 'nemo', 'actions', 'adb-ui-send.nemo_action'), content: nemo(sendLabel, '--send', 'any;dir;'), executable: false),
    (
      path: p.join(share, 'applications', 'adb-ui.desktop'),
      content: '[Desktop Entry]\n$mark\nType=Application\nName=ADB UI\nComment=Run adb commands from a simple UI\n'
          'Exec="$exe" %F\nIcon=${p.join(p.dirname(exe), 'data', 'flutter_assets', 'assets', 'logo.png')}\n'
          'Terminal=false\nCategories=Development;\nMimeType=application/vnd.android.package-archive;\n',
      executable: false,
    ),
  ];
}

class LinuxShellIntegration implements ShellIntegration {
  LinuxShellIntegration(this.exe, this.home);
  final String exe;
  final String home;

  List<LinuxMenuFile> get _files => linuxMenuFiles(exe, home);

  @override
  Future<ShellMenuStatus> status() async {
    if (home.isEmpty) return ShellMenuStatus.unsupported;
    final first = File(_files.first.path);
    if (!first.existsSync()) return ShellMenuStatus.notAdded;
    final text = first.readAsStringSync();
    return text.contains('$linuxMarker $exe\n') ? ShellMenuStatus.added : ShellMenuStatus.outdated;
  }

  @override
  Future<void> add() async {
    for (final f in _files) {
      final file = File(f.path)..createSync(recursive: true);
      file.writeAsStringSync(f.content);
      if (f.executable) await Process.run('chmod', ['+x', f.path]);
    }
    try {
      await Process.run('update-desktop-database', [p.join(home, '.local', 'share', 'applications')]);
    } on Object {
      // Optional: "Open With" also works after the next login.
    }
  }

  @override
  Future<void> remove() async {
    for (final f in _files) {
      final file = File(f.path);
      // Only files ADB UI wrote.
      if (file.existsSync() && file.readAsStringSync().contains(linuxMarker)) file.deleteSync();
    }
    LogFile.instance.dispath('[shell] right-click menu removed');
  }
}
