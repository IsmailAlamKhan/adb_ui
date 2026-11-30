import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../design/design.dart';
import '../../utils/utils.dart';
import '../adb/adb.dart';
import 'incoming_model.dart';
import 'incoming_view.dart';
import 'shell_integration.dart';

/// Files from outside the app (right-click menu, Open With, Dock, window drops), handled one
/// request at a time once home is showing. See spec/features/context-menu.md.
/// Whether the file manager shows ADB UI's entries; read from the system each time.
final shellMenuStatusProvider = FutureProvider.autoDispose<ShellMenuStatus>(
  (ref) => ref.read(shellIntegrationProvider).status(),
);

final incomingControllerProvider =
    StateNotifierProvider<IncomingController, List<IncomingRequest>>(IncomingController.new);

class IncomingController extends StateNotifier<List<IncomingRequest>> with NavigationController {
  IncomingController(this.ref)
      : eventBus = ref.read(eventBusProvider),
        super(const []) {
    // A request waiting for a phone is offered again when one connects.
    ref.listen<AsyncValue<List<AdbDevice>>>(connectedDevicesProvider, (prev, next) {
      final before = prev?.valueOrNull?.any((d) => d.isOnline) ?? false;
      final now = next.valueOrNull?.any((d) => d.isOnline) ?? false;
      if (!before && now) _offerWaiting();
    });
  }

  final Ref ref;
  @override
  final EventBus eventBus;

  /// Requests arriving within this window are merged (Windows starts one process per file).
  static const gatherWindow = Duration(milliseconds: 600);

  Timer? _gather;
  bool _homeReady = false;
  bool _busy = false;

  /// Requests that found no phone online; offered again when one connects.
  final _waiting = <IncomingRequest>[];

  void add(IncomingRequest request) {
    final resolved = request.resolve();
    if (resolved.isEmpty || !mounted) return;
    state = mergeIncoming([...state, ...resolved]);
    _gather?.cancel();
    _gather = Timer(gatherWindow, _drain);
  }

  /// Home is showing (after onboarding / Setup): pending requests can run.
  void homeReady() {
    if (_homeReady) return;
    _homeReady = true;
    _drain();
  }

  Future<void> _drain() async {
    if (!_homeReady || _busy || !mounted || state.isEmpty) return;
    _busy = true;
    try {
      await _bringToFront();
      while (mounted && state.isNotEmpty) {
        final next = state.first;
        state = state.sublist(1);
        await _run(next);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _run(IncomingRequest request) async {
    final devices = (ref.read(connectedDevicesProvider).valueOrNull ?? const <AdbDevice>[])
        .where((d) => d.isOnline)
        .toList();
    final adb = ref.read(adbControllerProvider);
    final install = request.action == IncomingAction.install;
    if (devices.isEmpty) {
      _waiting.add(request);
      showToast(
        tone: ToastTone.info,
        title: 'Connect a phone first',
        message: 'Then ADB UI will offer to ${install ? 'install' : 'send'} ${describePaths(request.paths)}.',
        actions: [('Add device', adb.addDevice)],
      );
      return;
    }
    final AdbDevice? device;
    if (devices.length == 1) {
      device = devices.single;
    } else {
      final selected = ref.read(selectedDeviceProvider);
      device = await showDialog<AdbDevice>(
        pageBuilder: (_) => IncomingDeviceDialog(
          devices: devices,
          request: request,
          initial: selected != null && devices.contains(selected) ? selected : devices.first,
        ),
      );
    }
    if (device == null) return;
    switch (request.action) {
      case IncomingAction.install:
        final apks = request.paths.where(isApk).toList();
        if (apks.length < request.paths.length) {
          showToast(tone: ToastTone.info, title: 'Only .apk files can be installed');
        }
        if (apks.isNotEmpty) await adb.installFiles(device, apks);
      case IncomingAction.send:
        await adb.sendFiles(device, request.paths);
      case IncomingAction.open:
        for (final r in request.resolve()) {
          await _run(r);
        }
    }
  }

  /// Adds (or updates) or removes the right-click menu entries (Windows, Linux).
  Future<void> setShellMenu(bool on) async {
    final shell = ref.read(shellIntegrationProvider);
    try {
      if (on) {
        await shell.remove(); // drops entries for an old path first
        await shell.add();
        showSuccess('Right-click menu added', message: 'Right-click an .apk or any file to use it.');
      } else {
        await shell.remove();
        showSuccess('Right-click menu removed');
      }
    } on Object catch (e, s) {
      LogFile.instance.dispath('[shell] changing the right-click menu failed', error: e, stackTrace: s);
      showError(e);
    } finally {
      ref.invalidate(shellMenuStatusProvider);
    }
  }

  void _offerWaiting() {
    if (_waiting.isEmpty || !mounted) return;
    final waiting = mergeIncoming(_waiting);
    _waiting.clear();
    final device = (ref.read(connectedDevicesProvider).valueOrNull ?? const <AdbDevice>[])
        .firstWhere((d) => d.isOnline);
    for (final r in waiting) {
      final install = r.action == IncomingAction.install;
      showToast(
        tone: ToastTone.info,
        title: '${install ? 'Install' : 'Send'} ${describePaths(r.paths)} on ${device.displayName}?',
        actions: [
          (install ? 'Install' : 'Send', () => add(r)),
        ],
        duration: const Duration(seconds: 20),
      );
    }
  }

  Future<void> _bringToFront() async {
    try {
      await windowManager.ensureInitialized();
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    } catch (e) {
      logError('Could not bring the window to the front', error: e);
    }
  }
}
