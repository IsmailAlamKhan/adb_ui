import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../design/design.dart';
import '../adb/adb.dart';
import 'incoming_model.dart';

/// "Install on which phone?" / "Send to which phone?" when more than one is online.
/// Pops the chosen [AdbDevice], or null on Cancel. See spec/features/context-menu.md.
class IncomingDeviceDialog extends HookWidget {
  const IncomingDeviceDialog({super.key, required this.devices, required this.request, required this.initial});

  final List<AdbDevice> devices;
  final IncomingRequest request;
  final AdbDevice initial;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final text = Theme.of(context).textTheme;
    final selected = useState(initial);
    final install = request.action == IncomingAction.install;

    return Dialog(
      insetPadding: dialogInset(context),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(install ? 'Install on which phone?' : 'Send to which phone?', style: text.headlineSmall),
              const SizedBox(height: 8),
              Text(
                describePaths(request.paths, noun: install ? 'APKs' : 'files'),
                style: TextStyle(color: t.textMuted),
              ),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final d in devices)
                        InkWell(
                          borderRadius: t.borderRadius,
                          onTap: () => selected.value = d,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                            child: Row(
                              children: [
                                Icon(
                                  selected.value == d
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 20,
                                  color: selected.value == d ? t.accent : t.textMuted,
                                ),
                                const SizedBox(width: 12),
                                Icon(d.isWireless ? Icons.wifi_rounded : Icons.usb_rounded, size: 18, color: t.textMuted),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(d.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${d.isWireless ? 'Wi-Fi' : 'USB'} · ${d.id}',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: t.textMuted, fontSize: 12),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  FilledButton(
                    autofocus: true,
                    onPressed: () => Navigator.of(context).pop(selected.value),
                    child: Text(install ? 'Install' : 'Next'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
