import 'dart:async';
import 'dart:io';

// Retain the original project's compatible SDK facade.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_update_service.dart';

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.updates,
    required this.automaticChecks,
    required this.onAutomaticChecksChanged,
    required this.beforeInstall,
    this.initialUpdate,
  });

  final UpdateClient updates;
  final bool automaticChecks;
  final Future<void> Function(bool) onAutomaticChecksChanged;
  final Future<bool> Function() beforeInstall;
  final AppUpdate? initialUpdate;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

enum _Phase {
  checking,
  current,
  available,
  downloading,
  ready,
  failed,
  unsupported,
}

class _AppUpdateDialogState extends State<AppUpdateDialog>
    with WidgetsBindingObserver {
  late bool _automatic;
  _Phase _phase = _Phase.checking;
  InstalledApp? _installed;
  AppUpdate? _update;
  PreparedUpdate? _prepared;
  UpdateCancellation? _cancellation;
  int _received = 0;
  int _total = 0;
  bool _canInstall = false;
  bool _actionBusy = false;
  bool _installerOpened = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _automatic = widget.automaticChecks;
    WidgetsBinding.instance.addObserver(this);
    if (!widget.updates.isSupported) {
      _phase = _Phase.unsupported;
    } else {
      unawaited(_check(initial: widget.initialUpdate));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _prepared != null) {
      unawaited(_refreshPermission());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancellation?.cancel();
    super.dispose();
  }

  Future<void> _check({AppUpdate? initial}) async {
    setState(() {
      _phase = _Phase.checking;
      _error = null;
    });
    try {
      final installed = await widget.updates.installedApp();
      final update = initial ?? await widget.updates.check();
      if (!mounted) return;
      setState(() {
        _installed = installed;
        _update = update;
        _phase = update == null ? _Phase.current : _Phase.available;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _explain(error);
          _phase = _Phase.failed;
        });
      }
    }
  }

  Future<void> _download() async {
    final update = _update;
    if (update == null || _phase == _Phase.downloading) return;
    final cancellation = UpdateCancellation();
    _cancellation = cancellation;
    setState(() {
      _phase = _Phase.downloading;
      _error = null;
      _received = 0;
      _total = update.bytes;
    });
    try {
      final prepared = await widget.updates.download(
        update,
        cancellation: cancellation,
        onProgress: (received, total) {
          if (!mounted || cancellation.isCancelled) return;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted || cancellation.isCancelled) return;
      _prepared = prepared;
      final allowed = await widget.updates.canInstallUpdates();
      if (!mounted || cancellation.isCancelled) return;
      setState(() {
        _canInstall = allowed;
        _phase = _Phase.ready;
      });
    } catch (error) {
      if (mounted && !cancellation.isCancelled) {
        setState(() {
          _error = _explain(error);
          _phase = _Phase.available;
        });
      }
    }
  }

  Future<void> _refreshPermission() async {
    try {
      final allowed = await widget.updates.canInstallUpdates();
      if (mounted) setState(() => _canInstall = allowed);
    } catch (_) {
      // Keep the explicit permission button; never auto-start installation.
    }
  }

  Future<void> _installOrAllow() async {
    if (_actionBusy || _prepared == null) return;
    setState(() {
      _actionBusy = true;
      _error = null;
    });
    try {
      if (!await widget.beforeInstall()) {
        if (mounted) {
          setState(
            () => _error = 'Your notes could not be saved. Resolve the save error before installing an update.',
          );
        }
        return;
      }
      if (!mounted) return;
      final allowed = await widget.updates.canInstallUpdates();
      if (!mounted) return;
      if (!allowed) {
        await widget.updates.requestInstallPermission();
        if (mounted) {
          setState(() {
            _canInstall = false;
            _error = 'Allow updates from Poppy’s Notes in Android settings, then return and tap Install update. Nothing installs automatically.';
          });
        }
        return;
      }
      await widget.updates.install(_prepared!);
      if (mounted) {
        setState(() {
          _canInstall = true;
          _installerOpened = true;
        });
      }
    } catch (error) {
      if (!mounted) return;
      if (error is PlatformException &&
          error.code == 'install_permission_required') {
        setState(() {
          _canInstall = false;
          _error =
              'Android needs your permission to install updates from this app.';
        });
      } else {
        setState(() => _error = _explain(error));
      }
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  String _explain(Object error) {
    if (error is SocketException || error is TimeoutException) {
      return 'Could not reach GitHub. Your notes still work offline. Check your connection and try again.';
    }
    if (error is FormatException) {
      return 'The release or APK did not pass validation. Nothing was installed. Try again later.';
    }
    if (error is UpdateException) {
      return '${error.message} Your notes still work offline; nothing was installed.';
    }
    return 'The update could not be checked, verified or opened. Nothing was installed. Check your connection and try again.';
  }

  void _close() {
    if (_actionBusy) return;
    _cancellation?.cancel();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final update = _update;
    return PopScope(
      canPop: !_actionBusy,
      child: AlertDialog(
        scrollable: true,
        title: const Text('App updates'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_installed != null)
                Text(
                  'Installed: ${_installed!.versionName} (build ${_installed!.versionCode})',
                ),
              if (_phase == _Phase.unsupported)
                const Text(
                  'In-app APK updating is available in the Android app. Your notes remain available offline.',
                ),
              if (widget.updates.isSupported) ...[
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  key: const ValueKey('automatic-update-checks'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Check automatically'),
                  subtitle: const Text(
                    'At most daily while idle. Only public GitHub release information is checked; notes are never uploaded.',
                  ),
                  value: _automatic,
                  onChanged: (value) async {
                    setState(() => _automatic = value);
                    try {
                      await widget.onAutomaticChecksChanged(value);
                    } catch (_) {
                      if (mounted) {
                        setState(() {
                          _automatic = !value;
                          _error = 'This preference could not be saved. Please try again.';
                        });
                      }
                    }
                  },
                ),
                const SizedBox(height: 12),
              ],
              if (_phase == _Phase.checking) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                const Text('Checking GitHub releases…'),
              ],
              if (_phase == _Phase.current)
                const Text(
                  'You’re up to date. No newer compatible, verifiable APK is available.',
                ),
              if (update != null && _phase != _Phase.checking) ...[
                Text(
                  'Version ${update.version}${update.prerelease ? ' — preview' : ''}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  '${(update.bytes / (1024 * 1024)).toStringAsFixed(1)} MB download from tlorne96/PoppysNotes on GitHub.',
                ),
                const SizedBox(height: 12),
                const Text(
                  'Export a backup first. Update the existing app; do not uninstall or clear its data. Downloading does not install it.',
                ),
                if (update.notes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    update.notes.length > 8000
                        ? '${update.notes.substring(0, 8000)}\n…'
                        : update.notes,
                  ),
                ],
              ],
              if (_phase == _Phase.downloading) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value: _total > 0
                      ? (_received / _total).clamp(0.0, 1.0)
                      : null,
                ),
                const SizedBox(height: 8),
                Text(
                  _received >= _total && _total > 0
                      ? 'Verifying the APK…'
                      : 'Downloading: ${(_received / (1024 * 1024)).toStringAsFixed(1)} / ${(_total / (1024 * 1024)).toStringAsFixed(1)} MB',
                ),
              ],
              if (_phase == _Phase.ready) ...[
                const SizedBox(height: 12),
                const Text(
                  'Downloaded and verified. Android will ask you to confirm the update.',
                ),
                if (_installerOpened)
                  const Text(
                    'Android’s installer was opened. Confirm Update there. If you cancelled it, you can try again.',
                  ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _actionBusy ? null : _close,
            child: Text(
              _phase == _Phase.downloading || _phase == _Phase.checking
                  ? 'Cancel'
                  : _phase == _Phase.available
                  ? 'Later'
                  : 'Close',
            ),
          ),
          if (_phase == _Phase.current || _phase == _Phase.failed)
            FilledButton(
              onPressed: () => _check(),
              child: const Text('Check again'),
            ),
          if (_phase == _Phase.available)
            FilledButton(
              onPressed: _download,
              child: const Text('Download update'),
            ),
          if (_phase == _Phase.ready)
            FilledButton(
              onPressed: _actionBusy ? null : _installOrAllow,
              child: _actionBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_canInstall ? 'Install update' : 'Allow installation'),
            ),
        ],
      ),
    );
  }
}
