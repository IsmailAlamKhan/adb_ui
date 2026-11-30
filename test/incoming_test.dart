import 'dart:io';

import 'package:adb_ui/app/design/design.dart';
import 'package:adb_ui/app/features/features.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseIncomingArguments', () {
    test('install and send flags', () {
      expect(parseIncomingArguments(['--install', '/a/x.apk', '/a/y.apk']), [
        const IncomingRequest(IncomingAction.install, ['/a/x.apk', '/a/y.apk']),
      ]);
      expect(parseIncomingArguments(['--send', r'C:\Users\me\photo.jpg']), [
        const IncomingRequest(IncomingAction.send, [r'C:\Users\me\photo.jpg']),
      ]);
    });

    test('bare paths are open; unknown flags are skipped', () {
      expect(parseIncomingArguments(['-psn_0_12345', '/a/x.apk', '/a/notes.txt']), [
        const IncomingRequest(IncomingAction.open, ['/a/x.apk', '/a/notes.txt']),
      ]);
      expect(parseIncomingArguments(const []), isEmpty);
    });
  });

  test('open resolves to install for APKs and send for the rest', () {
    const r = IncomingRequest(IncomingAction.open, ['/a/x.APK', '/a/dir', '/a/y.apk']);
    expect(r.resolve(), [
      const IncomingRequest(IncomingAction.install, ['/a/x.APK', '/a/y.apk']),
      const IncomingRequest(IncomingAction.send, ['/a/dir']),
    ]);
  });

  test('mergeIncoming joins one action and drops duplicates', () {
    expect(
      mergeIncoming(const [
        IncomingRequest(IncomingAction.install, ['/a.apk']),
        IncomingRequest(IncomingAction.send, ['/b']),
        IncomingRequest(IncomingAction.install, ['/c.apk', '/a.apk']),
      ]),
      const [
        IncomingRequest(IncomingAction.install, ['/a.apk', '/c.apk']),
        IncomingRequest(IncomingAction.send, ['/b']),
      ],
    );
  });

  test('describePaths', () {
    expect(describePaths(['/x/app.apk']), 'app.apk');
    expect(describePaths([r'C:\x\folder\']), 'folder');
    expect(describePaths(['/a', '/b', '/c'], noun: 'APKs'), '3 APKs');
  });

  group('handoff messages', () {
    const token = 'abc';
    bool exists(String p) => p != '/gone';

    test('round trip keeps existing absolute paths', () {
      final line = encodeHandoffMessage(token, const IncomingRequest(IncomingAction.send, ['/a', 'relative', '/gone']));
      expect(decodeHandoffMessage(line, token, exists: exists), const IncomingRequest(IncomingAction.send, ['/a']));
    });

    test('a wrong token or junk is refused', () {
      final line = encodeHandoffMessage('other', const IncomingRequest(IncomingAction.install, ['/a.apk']));
      expect(decodeHandoffMessage(line, token, exists: exists), isNull);
      expect(decodeHandoffMessage('not json', token, exists: exists), isNull);
      expect(decodeHandoffMessage('{"token":"abc","action":"nope","paths":["/a"]}', token, exists: exists), isNull);
    });
  });

  group('Windows registry', () {
    const exe = r'C:\Program Files\ADB UI\adb_ui.exe';

    test('values for the three keys, commands quoted', () {
      final values = windowsMenuValues(exe);
      expect(values, hasLength(12));
      final install = values.firstWhere((v) => v.key == '$windowsInstallKey\\command');
      expect(install.name, isNull);
      expect(install.data, r'"C:\Program Files\ADB UI\adb_ui.exe" --install "%1"');
      expect(values.where((v) => v.name == 'MUIVerb').map((v) => v.data).toSet(), {installLabel, sendLabel});
    });

    test('reg add arguments', () {
      expect(regAddArguments((key: r'HKCU\X', name: null, data: 'd')), ['add', r'HKCU\X', '/ve', '/t', 'REG_SZ', '/d', 'd', '/f']);
      expect(regAddArguments((key: r'HKCU\X', name: 'Icon', data: 'i')),
          ['add', r'HKCU\X', '/v', 'Icon', '/t', 'REG_SZ', '/d', 'i', '/f']);
    });
  });

  test('Linux menu files are marked with the executable', () {
    final files = linuxMenuFiles('/opt/adb ui/adb_ui', '/home/me');
    expect(files.map((f) => f.path), contains('/home/me/.local/share/nautilus/scripts/$installLabel'));
    expect(files.map((f) => f.path), contains('/home/me/.local/share/kio/servicemenus/adb-ui-send.desktop'));
    for (final f in files) {
      expect(f.content, contains('$linuxMarker /opt/adb ui/adb_ui\n'));
    }
    final dolphin = files.firstWhere((f) => f.path.endsWith('adb-ui-install.desktop'));
    expect(dolphin.content, contains('Exec="/opt/adb ui/adb_ui" --install %F'));
    expect(dolphin.content, contains('MimeType=application/vnd.android.package-archive;'));
  });

  testWidgets('device dialog lists phones and returns the chosen one', (tester) async {
    const a = AdbDevice(id: 'AAA', type: 'device', model: 'Pixel 10 Pro');
    const b = AdbDevice(id: '192.168.1.5:5555', type: 'device', model: 'Galaxy S25');
    AdbDevice? chosen;
    await tester.pumpWidget(MaterialApp(
      theme: AppThemeFactory.build(AppStyle.workbench, Brightness.light),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => chosen = await showDialog<AdbDevice>(
              context: context,
              builder: (_) => const IncomingDeviceDialog(
                devices: [a, b],
                request: IncomingRequest(IncomingAction.install, ['/x/app.apk']),
                initial: a,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Install on which phone?'), findsOneWidget);
    expect(find.text('app.apk'), findsOneWidget);
    await tester.tap(find.text('Galaxy S25'));
    await tester.pump();
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(chosen, b);
    expect(tester.takeException(), isNull);
  });

  test('handoff over a real socket: a second launch hands its files to the first', () async {
    final dir = Directory.systemTemp.createTempSync('adbui-handoff');
    addTearDown(() async {
      await Handoff.close();
      Handoff.directoryOverride = null;
      dir.deleteSync(recursive: true);
    });
    Handoff.directoryOverride = dir;
    final apk = File('${dir.path}/app.apk')..writeAsStringSync('x');

    // Nothing running yet: the launch keeps going as the app.
    expect(await Handoff.sendToRunning([IncomingRequest(IncomingAction.install, [apk.path])]), isFalse);

    final got = <IncomingRequest>[];
    await Handoff.listen(got.add);
    final sent = await Handoff.sendToRunning([
      IncomingRequest(IncomingAction.install, [apk.path]),
      IncomingRequest(IncomingAction.send, [dir.path]),
    ]);
    expect(sent, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(got, [
      IncomingRequest(IncomingAction.install, [apk.path]),
      IncomingRequest(IncomingAction.send, [dir.path]),
    ]);

    // A running app that refuses (the file is gone) still counts: no second app.
    expect(await Handoff.sendToRunning([IncomingRequest(IncomingAction.install, ['${dir.path}/gone.apk'])]), isTrue);
    expect(got, hasLength(2));
  });
}
