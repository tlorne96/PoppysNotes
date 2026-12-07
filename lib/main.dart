import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
// Retain the SDK facade for compatibility with the original Flutter project.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/notebook.dart';
import 'services/app_update_service.dart';
import 'services/workspace_store.dart';
import 'widgets/app_update_dialog.dart';
import 'widgets/note_canvas.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.store, this.updates});
  final WorkspaceStore? store;
  final UpdateClient? updates;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  WorkspaceStore? _store;
  Workspace? _workspace;
  SharedPreferences? _preferences;
  final _canvas = GlobalKey<NoteCanvasState>();
  final _navigator = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _histories = <String, PageHistory>{};
  final _search = TextEditingController();
  Timer? _saveTimer;
  bool _dark = false;
  bool _busy = false;
  int _revision = 0;
  int _savedRevision = 0;
  int _writes = 0;
  String? _error;
  String? _saveError;
  List<String> _warnings = [];
  CanvasTool _tool = CanvasTool.draw;
  String _pen = 'ballpoint';
  int _ink = 0xff263f52;
  double _width = 3;
  double _fontSize = 24;
  bool _bold = false;
  bool _partialEraser = false;
  String _query = '';

  late final UpdateClient _updates;
  Timer? _updateTimer;
  DateTime? _lastUpdateAttempt;
  bool _automaticUpdates = true;
  bool _appActive = true;
  bool _updateCheckRunning = false;
  bool _updateDialogOpen = false;
  AppUpdate? _pendingUpdate;
  String? _announcedUpdate;

  @override
  void initState() {
    super.initState();
    _updates = widget.updates ?? GitHubUpdateClient();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final store =
          widget.store ??
          WorkspaceStore(
            directory: Directory(
              '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}PoppysNotes',
            ),
            preferences: preferences,
          );
      final result = await store.load();
      if (!mounted) return;
      var automaticUpdates = true;
      DateTime? lastAttempt;
      try {
        automaticUpdates =
            preferences.getBool('notebook_pro.auto_updates') ?? true;
        final stamp = preferences.getInt('notebook_pro.update_last_attempt_ms');
        if (stamp != null &&
            stamp >= 0 &&
            stamp <= DateTime.now().millisecondsSinceEpoch) {
          lastAttempt = DateTime.fromMillisecondsSinceEpoch(stamp);
        }
      } catch (_) {
        // An update preference must never prevent opening existing notebooks.
      }
      setState(() {
        _preferences = preferences;
        _store = store;
        _workspace = result.workspace;
        _warnings = result.warnings;
        _dark = preferences.getBool('notebook_pro.dark_mode') ?? false;
        _error = null;
        _automaticUpdates = automaticUpdates;
        _lastUpdateAttempt = lastAttempt;
      });
      _scheduleUpdateCheck();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              'Your notes could not be opened. Existing data has not been reset.\n$error',
        );
      }
    }
  }

  PageHistory get _history =>
      _histories.putIfAbsent(_workspace!.page.id, PageHistory.new);

  void _beforeEdit() => _history.recordBefore(_workspace!.page);
  void _beforeInk() => _history.recordBeforeInkAppend(_workspace!.page);

  void _inkActivityChanged(bool active) {
    _saveTimer?.cancel();
    if (!active && _savedRevision != _revision) _scheduleSave();
    if (!active && _pendingUpdate != null) _scheduleUpdateCheck();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 450),
      () => unawaited(_flush()),
    );
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      _revision++;
      _saveError = null;
    });
    _scheduleSave();
  }

  Future<void> _flush() async {
    _saveTimer?.cancel();
    final workspace = _workspace;
    final store = _store;
    if (workspace == null || store == null || _savedRevision == _revision) {
      return;
    }
    // JSON capture/validation must not steal a frame from an active pen stroke.
    // A new stroke also cancels the idle timer; lifecycle flushing finishes ink.
    if (_canvas.currentState?.isInking ?? false) {
      _scheduleSave();
      return;
    }
    final revision = _revision;
    if (mounted) setState(() => _writes++);
    try {
      await store.save(workspace);
      if (mounted) {
        setState(() {
          if (revision > _savedRevision) _savedRevision = revision;
          _saveError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _saveError = 'Could not save. Your edits are still open. $error',
        );
      }
    } finally {
      if (mounted) setState(() => _writes--);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    if (state != AppLifecycleState.resumed) {
      _updateTimer?.cancel();
      _canvas.currentState?.finishStroke();
      unawaited(_flush());
    } else {
      _scheduleUpdateCheck();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _updateTimer?.cancel();
    _updates.dispose();
    // File writes are queued by the store; do not cancel the final snapshot.
    if (_workspace != null && _store != null && _savedRevision != _revision) {
      unawaited(_store!.save(_workspace!).catchError((Object _) {}));
    }
    _search.dispose();
    super.dispose();
  }

  void _scheduleUpdateCheck([Duration delay = const Duration(seconds: 6)]) {
    _updateTimer?.cancel();
    if (!mounted ||
        !_updates.isSupported ||
        !_automaticUpdates ||
        !_appActive ||
        _workspace == null ||
        _updateDialogOpen) {
      return;
    }
    _updateTimer = Timer(delay, () {
      if (_pendingUpdate != null) {
        _announcePendingUpdate();
      } else {
        unawaited(_checkAutomaticUpdate());
      }
    });
  }

  Future<void> _checkAutomaticUpdate() async {
    if (!mounted ||
        !_automaticUpdates ||
        !_appActive ||
        _updateCheckRunning ||
        _updateDialogOpen ||
        !_updates.isSupported ||
        _workspace == null) {
      return;
    }
    final elapsed = _lastUpdateAttempt == null
        ? const Duration(days: 2)
        : DateTime.now().difference(_lastUpdateAttempt!);
    if (elapsed < const Duration(days: 1)) {
      _scheduleUpdateCheck(const Duration(days: 1) - elapsed);
      return;
    }
    if ((_canvas.currentState?.isInking ?? false) ||
        _busy ||
        _writes > 0 ||
        _savedRevision != _revision) {
      _scheduleUpdateCheck(const Duration(seconds: 20));
      return;
    }
    _updateCheckRunning = true;
    _lastUpdateAttempt = DateTime.now();
    try {
      try {
        await _preferences?.setInt(
          'notebook_pro.update_last_attempt_ms',
          _lastUpdateAttempt!.millisecondsSinceEpoch,
        );
      } catch (_) {
        // Memory still rate-limits attempts if preference persistence fails.
      }
      final update = await _updates.check();
      if (!mounted || !_automaticUpdates) return;
      if (update != null) {
        _pendingUpdate = update;
        _announcePendingUpdate();
      }
    } catch (_) {
      // Offline/rate-limited checks are quiet. Manual checks show useful errors.
    } finally {
      _updateCheckRunning = false;
      if (mounted && _pendingUpdate == null) {
        _scheduleUpdateCheck(const Duration(days: 1));
      }
    }
  }

  void _announcePendingUpdate() {
    final update = _pendingUpdate;
    if (update == null || !mounted) return;
    if (!_appActive || _updateDialogOpen) return;
    if ((_canvas.currentState?.isInking ?? false) ||
        _busy ||
        _writes > 0 ||
        _savedRevision != _revision) {
      _scheduleUpdateCheck(const Duration(seconds: 20));
      return;
    }
    _pendingUpdate = null;
    if (_announcedUpdate == update.tag) return;
    _announcedUpdate = update.tag;
    _messenger.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          'Poppy’s Notes ${update.version} is available${update.prerelease ? ' (preview)' : ''}.',
        ),
        duration: const Duration(seconds: 12),
        action: SnackBarAction(
          label: 'View update',
          onPressed: () => unawaited(_openUpdateDialog(initial: update)),
        ),
      ),
    );
  }

  Future<void> _setAutomaticUpdates(bool enabled) async {
    final preferences = _preferences;
    if (preferences == null ||
        !await preferences.setBool('notebook_pro.auto_updates', enabled)) {
      throw StateError('Update preference could not be saved.');
    }
    if (!mounted) return;
    setState(() => _automaticUpdates = enabled);
    if (enabled) {
      _scheduleUpdateCheck();
    } else {
      _updateTimer?.cancel();
      _pendingUpdate = null;
    }
  }

  Future<bool> _prepareUpdateInstall() async {
    if (_busy || _workspace == null) return false;
    _canvas.currentState?.finishStroke();
    await _flush();
    return mounted && _savedRevision == _revision && _writes == 0;
  }

  Future<void> _openUpdateDialog({AppUpdate? initial}) async {
    if (_updateDialogOpen || _busy || !mounted) return;
    _updateDialogOpen = true;
    _updateTimer?.cancel();
    try {
      await showDialog<void>(
        context: _navigator.currentContext!,
        barrierDismissible: false,
        builder: (context) => AppUpdateDialog(
          updates: _updates,
          automaticChecks: _automaticUpdates,
          onAutomaticChecksChanged: _setAutomaticUpdates,
          beforeInstall: _prepareUpdateInstall,
          initialUpdate: initial,
        ),
      );
    } finally {
      _updateDialogOpen = false;
      if (mounted) _scheduleUpdateCheck();
    }
  }

  void _undo({bool redo = false}) {
    _canvas.currentState?.finishStroke();
    final workspace = _workspace!;
    final replacement = redo
        ? _history.redo(workspace.page)
        : _history.undo(workspace.page);
    if (replacement == null) return;
    final index = workspace.section.pages.indexWhere(
      (page) => page.id == replacement.id,
    );
    workspace.section.pages[index] = replacement;
    _changed();
  }

  void _select(Notebook notebook, NoteSection section, NotePage page) {
    _canvas.currentState?.finishStroke();
    final workspace = _workspace!;
    workspace.currentNotebookId = notebook.id;
    workspace.currentSectionId = section.id;
    workspace.currentPageId = page.id;
    _changed();
  }

  Future<String?> _name(String title, String initial) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: _navigator.currentContext!,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 160,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) Navigator.pop(context, value.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    // Dialog dismissal animations can retain the field for one more frame.
    Future<void>.delayed(const Duration(seconds: 1), controller.dispose);
    return result;
  }

  Future<void> _addNotebook() async {
    final name = await _name('New notebook', 'My notebook');
    if (!mounted || name == null) return;
    _canvas.currentState?.finishStroke();
    final notebook = Notebook(name: name);
    _workspace!.notebooks.add(notebook);
    _select(
      notebook,
      notebook.sections.first,
      notebook.sections.first.pages.first,
    );
  }

  Future<void> _addSection() async {
    final name = await _name('New section', 'Notes');
    if (!mounted || name == null) return;
    final notebook = _workspace!.notebook;
    final section = NoteSection(
      name: name,
      color: _sectionColors[notebook.sections.length % _sectionColors.length],
    );
    notebook.sections.add(section);
    _select(notebook, section, section.pages.first);
  }

  void _addPage() {
    final workspace = _workspace!;
    final page = NotePage(title: 'Page ${workspace.section.pages.length + 1}');
    workspace.section.pages.add(page);
    _select(workspace.notebook, workspace.section, page);
  }

  Future<void> _renamePage(NotePage page) async {
    final name = await _name('Rename page', page.title);
    if (!mounted || name == null || name == page.title) return;
    if (page.id == _workspace!.page.id) _beforeEdit();
    page.title = name;
    _changed();
  }

  Future<void> _renameSection(NoteSection section) async {
    final name = await _name('Rename section', section.name);
    if (!mounted || name == null) return;
    section.name = name;
    _changed();
  }

  Future<void> _renameNotebook() async {
    final notebook = _workspace!.notebook;
    final name = await _name('Rename notebook', notebook.name);
    if (!mounted || name == null) return;
    notebook.name = name;
    _changed();
  }

  void _duplicatePage(NotePage page) {
    final json = page.toJson();
    json['id'] = newId();
    json['title'] = '${page.title} — copy';
    for (final key in ['strokes', 'texts', 'images']) {
      for (final item in json[key] as List<dynamic>) {
        (item as Map<String, dynamic>)['id'] = newId();
      }
    }
    final copy = NotePage.fromJson(json);
    _workspace!.section.pages.add(copy);
    _select(_workspace!.notebook, _workspace!.section, copy);
  }

  Future<void> _deletePage(NotePage page) async {
    final confirmed = await showDialog<bool>(
      context: _navigator.currentContext!,
      builder: (context) => AlertDialog(
        title: const Text('Delete this page?'),
        content: Text(
          '“${page.title}” and its contents will be removed. Export a backup first if you may need it again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete page'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    _canvas.currentState?.finishStroke();
    final workspace = _workspace!;
    workspace.section.pages.removeWhere((item) => item.id == page.id);
    _histories.remove(page.id);
    if (workspace.section.pages.isEmpty) {
      workspace.section.pages.add(NotePage());
    }
    _select(
      workspace.notebook,
      workspace.section,
      workspace.section.pages.first,
    );
  }

  Future<void> _media({bool camera = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    // Capture the target page before opening the native picker.
    final target = _workspace!.page;
    try {
      final isMobile = Platform.isAndroid || Platform.isIOS;
      final bytes = isMobile
          ? await (await ImagePicker().pickImage(
              source: camera ? ImageSource.camera : ImageSource.gallery,
              imageQuality: 90,
            ))?.readAsBytes()
          : await (await FilePicker.pickFile(type: FileType.image))
                ?.readAsBytes();
      if (!mounted || bytes == null) return;
      if (bytes.length > 20 * 1024 * 1024) {
        throw const FormatException('Choose an image smaller than 20 MB.');
      }
      if (_workspace!.page.id != target.id) {
        throw StateError(
          'The destination page changed. Please select it and try again.',
        );
      }
      await _canvas.currentState!.addImage(bytes);
    } catch (error) {
      if (mounted) _message('Image could not be added: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      _canvas.currentState?.finishStroke();
      await _flush();
      final bytes = _store!.exportBackup(_workspace!);
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await FilePicker.saveFile(
        fileName: 'PoppysNotes-$day.poppys',
        bytes: bytes,
        mimeType: 'application/json',
        dialogTitle: 'Export all notebooks',
      );
      if (mounted && saved != null) {
        _message('Backup exported, including notes, ink and images.');
      }
    } catch (error) {
      if (mounted) _message('Backup could not be exported: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: 'Import a Poppy’s Notes backup',
      );
      if (!mounted || file == null) return;
      if (await file.length() > WorkspaceStore.maxBackupBytes) {
        throw const FormatException(
          'Backup is larger than the 64 MB import limit.',
        );
      }
      final incoming = _store!.importBackup(await file.readAsBytes());
      if (!mounted) return;
      final accept = await showDialog<bool>(
        context: _navigator.currentContext!,
        builder: (context) => AlertDialog(
          title: const Text('Import notebooks?'),
          content: Text(
            'Add ${incoming.notebooks.length} notebook(s) from this backup. Your existing notes will not be replaced.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Import'),
            ),
          ],
        ),
      );
      if (!mounted || accept != true) return;
      _workspace!.notebooks.addAll(incoming.notebooks);
      _select(incoming.notebook, incoming.section, incoming.page);
      await _flush();
      if (mounted) _message('Notebooks imported. Existing notes were kept.');
    } catch (error) {
      if (mounted) _message('Backup could not be imported: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) =>
      _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _toggleTheme() async {
    setState(() => _dark = !_dark);
    await _preferences?.setBool('notebook_pro.dark_mode', _dark);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigator,
      scaffoldMessengerKey: _messenger,
      title: 'Poppy’s Notes',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: _dark ? Brightness.dark : Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff7854ac),
          brightness: _dark ? Brightness.dark : Brightness.light,
        ),
        scaffoldBackgroundColor: _dark
            ? const Color(0xff171717)
            : const Color(0xfff5f1ea),
      ),
      home: Builder(
        builder: (context) {
          if (_error != null) {
            return Scaffold(
              appBar: AppBar(title: const Text('Poppy’s Notes')),
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.warning_amber_outlined, size: 48),
                      const SizedBox(height: 16),
                      Text(_error!),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _load,
                        child: const Text('Retry opening notes'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          if (_workspace == null) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          final wide = MediaQuery.sizeOf(context).width >= 950;
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.keyZ,
                control: true,
              ): () =>
                  _undo(),
              const SingleActivator(
                LogicalKeyboardKey.keyY,
                control: true,
              ): () =>
                  _undo(redo: true),
              const SingleActivator(
                LogicalKeyboardKey.keyZ,
                control: true,
                shift: true,
              ): () =>
                  _undo(redo: true),
              const SingleActivator(
                LogicalKeyboardKey.keyS,
                control: true,
              ): () =>
                  unawaited(_flush()),
            },
            child: Focus(
              autofocus: true,
              child: Scaffold(
                appBar: AppBar(
                  title: const Text('Poppy’s Notes'),
                  actions: [
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    IconButton(
                      onPressed: _toggleTheme,
                      icon: Icon(
                        _dark
                            ? Icons.light_mode_outlined
                            : Icons.dark_mode_outlined,
                      ),
                      tooltip: _dark ? 'Use light mode' : 'Use dark mode',
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Notebook actions',
                      onSelected: (value) {
                        switch (value) {
                          case 'backup':
                            _export();
                          case 'import':
                            _import();
                          case 'rename':
                            _renameNotebook();
                          case 'updates':
                            unawaited(_openUpdateDialog());
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('Rename notebook'),
                        ),
                        PopupMenuItem(
                          value: 'backup',
                          enabled: !_busy,
                          child: const Text('Export all notebooks'),
                        ),
                        PopupMenuItem(
                          value: 'import',
                          enabled: !_busy,
                          child: const Text('Import backup'),
                        ),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          value: 'updates',
                          enabled: !_busy,
                          child: const Text('Check for updates'),
                        ),
                      ],
                    ),
                  ],
                ),
                drawer: wide
                    ? null
                    : Drawer(
                        width: 340,
                        child: SafeArea(
                          child: _navigation(context, closeOnSelect: true),
                        ),
                      ),
                body: Row(
                  children: [
                    if (wide) SizedBox(width: 300, child: _navigation(context)),
                    if (wide) const VerticalDivider(width: 1),
                    Expanded(
                      child: Column(
                        children: [
                          if (_warnings.isNotEmpty)
                            MaterialBanner(
                              content: Text(_warnings.join('\n')),
                              leading: const Icon(Icons.info_outline),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _warnings = []),
                                  child: const Text('Dismiss'),
                                ),
                              ],
                            ),
                          if (_saveError != null)
                            MaterialBanner(
                              content: Text(_saveError!),
                              leading: const Icon(Icons.error_outline),
                              actions: [
                                TextButton(
                                  onPressed: _flush,
                                  child: const Text('Retry save'),
                                ),
                              ],
                            ),
                          _pageHeader(context),
                          _toolbar(context),
                          Expanded(
                            child: NoteCanvas(
                              key: _canvas,
                              page: _workspace!.page,
                              tool: _tool,
                              penType: _pen,
                              inkColor: _ink,
                              penWidth: _width,
                              fontSize: _fontSize,
                              bold: _bold,
                              partialEraser: _partialEraser,
                              darkMode: _dark,
                              onBeforeEdit: _beforeEdit,
                              onChanged: _changed,
                              onBeforeInk: _beforeInk,
                              onInkActivityChanged: _inkActivityChanged,
                              onToolRequested: (tool) =>
                                  setState(() => _tool = tool),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _pageHeader(BuildContext context) {
    final workspace = _workspace!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${workspace.notebook.name} / ${workspace.section.name}',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                InkWell(
                  onTap: () => _renamePage(workspace.page),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      workspace.page.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Tooltip(
            message: _saveError != null
                ? 'Save failed'
                : _writes > 0 || _savedRevision != _revision
                ? 'Saving on this device'
                : 'Stored locally on this device',
            child: Icon(
              _saveError != null
                  ? Icons.cloud_off
                  : _writes > 0 || _savedRevision != _revision
                  ? Icons.sync
                  : Icons.offline_pin_outlined,
              size: 18,
            ),
          ),
          IconButton(
            onPressed: _history.canUndo ? () => _undo() : null,
            icon: const Icon(Icons.undo),
            tooltip: 'Undo',
          ),
          IconButton(
            onPressed: _history.canRedo ? () => _undo(redo: true) : null,
            icon: const Icon(Icons.redo),
            tooltip: 'Redo',
          ),
        ],
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final value in CanvasTool.values)
            ChoiceChip(
              label: Text(value.label),
              avatar: Icon(value.icon, size: 17),
              selected: _tool == value,
              onSelected: (_) {
                _canvas.currentState?.finishStroke();
                setState(() => _tool = value);
              },
            ),
          if (_tool == CanvasTool.text) ...[
            IconButton(
              onPressed: () => _canvas.currentState?.addText(),
              icon: const Icon(Icons.add_comment_outlined),
              tooltip: 'Add text box',
            ),
            DropdownButton<double>(
              value: _fontSize,
              items: [8.0, 10.0, 12.0, 18.0, 24.0, 32.0, 40.0]
                  .map(
                    (size) => DropdownMenuItem(
                      value: size,
                      child: Text('${size.toInt()} pt'),
                    ),
                  )
                  .toList(),
              onChanged: (size) => setState(() => _fontSize = size!),
            ),
            IconButton(
              isSelected: _bold,
              onPressed: () => setState(() => _bold = !_bold),
              icon: const Icon(Icons.format_bold),
              tooltip: 'Bold for new text',
            ),
          ],
          if (_tool == CanvasTool.draw) ...[
            DropdownButton<String>(
              value: _pen,
              items: ['ballpoint', 'marker', 'highlighter']
                  .map((pen) => DropdownMenuItem(value: pen, child: Text(pen)))
                  .toList(),
              onChanged: (pen) => setState(() {
                _pen = pen!;
                _width = pen == 'highlighter'
                    ? 24
                    : pen == 'marker'
                    ? 8
                    : 3;
              }),
            ),
            for (final color in _inkColors)
              IconButton(
                onPressed: () => setState(() => _ink = color),
                tooltip: 'Ink ${color.toRadixString(16)}',
                icon: Icon(
                  _ink == color ? Icons.check_circle : Icons.circle,
                  color: Color(color),
                  size: 22,
                ),
              ),
            SizedBox(
              width: 100,
              child: Slider(
                value: math.log(_width / 0.1) / math.log(320),
                label: '${_width.toStringAsFixed(2)} page units',
                onChanged: (value) =>
                    setState(() => _width = 0.1 * math.pow(320, value)),
              ),
            ),
            Text(
              _width < 1
                  ? _width.toStringAsFixed(2)
                  : _width.toStringAsFixed(1),
            ),
            ActionChip(
              tooltip: 'Set a 0.25-unit nib, then zoom in for tiny handwriting',
              label: const Text('Fine nib'),
              onPressed: () => setState(() {
                _pen = 'ballpoint';
                _width = 0.25;
              }),
            ),
          ],
          if (_tool == CanvasTool.eraser)
            FilterChip(
              label: const Text('Partial eraser'),
              selected: _partialEraser,
              onSelected: (value) => setState(() => _partialEraser = value),
            ),
          PopupMenuButton<String>(
            tooltip: 'Add media',
            icon: const Icon(Icons.add_photo_alternate_outlined),
            onSelected: (value) => _media(camera: value == 'camera'),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'image',
                enabled: !_busy,
                child: const Text('Choose image'),
              ),
              if (Platform.isAndroid || Platform.isIOS)
                PopupMenuItem(
                  value: 'camera',
                  enabled: !_busy,
                  child: const Text('Take a photo'),
                ),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: 'Page background',
            icon: const Icon(Icons.grid_on_outlined),
            onSelected: (value) {
              _beforeEdit();
              _workspace!.page.background = value;
              _changed();
            },
            itemBuilder: (_) => [
              for (final name in ['plain', 'ruled', 'grid'])
                PopupMenuItem(value: name, child: Text(name)),
            ],
          ),
          IconButton(
            onPressed: () => _canvas.currentState?.zoomBy(0.8),
            icon: const Icon(Icons.zoom_out),
            tooltip: 'Zoom out',
          ),
          IconButton(
            onPressed: () => _canvas.currentState?.zoomBy(1.25),
            icon: const Icon(Icons.zoom_in),
            tooltip: 'Zoom in',
          ),
          IconButton(
            onPressed: () => _canvas.currentState?.fitContent(),
            icon: const Icon(Icons.fit_screen),
            tooltip: 'Fit all notes',
          ),
        ],
      ),
    );
  }

  Widget _navigation(BuildContext context, {bool closeOnSelect = false}) {
    final workspace = _workspace!;
    void select(Notebook notebook, NoteSection section, NotePage page) {
      _select(notebook, section, page);
      if (closeOnSelect) Navigator.pop(context);
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _search,
            decoration: InputDecoration(
              hintText: 'Search all notes',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                      icon: const Icon(Icons.close),
                    ),
            ),
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: workspace.notebook.id,
                  items: workspace.notebooks
                      .map(
                        (notebook) => DropdownMenuItem(
                          value: notebook.id,
                          child: Text(
                            notebook.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (id) {
                    final notebook = workspace.notebooks.firstWhere(
                      (item) => item.id == id,
                    );
                    select(
                      notebook,
                      notebook.sections.first,
                      notebook.sections.first.pages.first,
                    );
                  },
                ),
              ),
              IconButton(
                onPressed: _addNotebook,
                icon: const Icon(Icons.create_new_folder_outlined),
                tooltip: 'New notebook',
              ),
            ],
          ),
        ),
        if (_query.isNotEmpty)
          Expanded(child: _searchResults(select))
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'SECTIONS',
                    style: TextStyle(fontSize: 11, letterSpacing: 1.5),
                  ),
                ),
                IconButton(
                  onPressed: _addSection,
                  icon: const Icon(Icons.add),
                  tooltip: 'New section',
                ),
              ],
            ),
          ),
          SizedBox(
            height: 150,
            child: ListView(
              children: [
                for (final section in workspace.notebook.sections)
                  ListTile(
                    dense: true,
                    selected: section.id == workspace.section.id,
                    leading: Icon(
                      Icons.tab,
                      color: Color(section.color),
                      size: 21,
                    ),
                    title: Text(
                      section.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      onPressed: () => _renameSection(section),
                      icon: const Icon(Icons.edit_outlined, size: 17),
                      tooltip: 'Rename section',
                    ),
                    onTap: () => select(
                      workspace.notebook,
                      section,
                      section.pages.first,
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'PAGES',
                    style: TextStyle(fontSize: 11, letterSpacing: 1.5),
                  ),
                ),
                IconButton(
                  onPressed: _addPage,
                  icon: const Icon(Icons.note_add_outlined),
                  tooltip: 'Add page',
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final page in workspace.section.pages)
                  ListTile(
                    selected: page.id == workspace.page.id,
                    leading: const Icon(Icons.description_outlined, size: 20),
                    title: Text(
                      page.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: page.texts.isEmpty
                        ? null
                        : Text(
                            page.texts.map((text) => text.text).join(' '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    onTap: () =>
                        select(workspace.notebook, workspace.section, page),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'Page actions',
                      onSelected: (value) {
                        switch (value) {
                          case 'rename':
                            _renamePage(page);
                          case 'copy':
                            _duplicatePage(page);
                          case 'delete':
                            _deletePage(page);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'rename',
                          child: Text('Rename page'),
                        ),
                        PopupMenuItem(
                          value: 'copy',
                          child: Text('Duplicate page'),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete page'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        const Padding(
          padding: EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.lock_outline, size: 15),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Offline • stored on this device',
                  style: TextStyle(fontSize: 12),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _searchResults(void Function(Notebook, NoteSection, NotePage) select) {
    final results = <Widget>[];
    for (final notebook in _workspace!.notebooks) {
      for (final section in notebook.sections) {
        for (final page in section.pages) {
          if ('${page.title} ${page.texts.map((text) => text.text).join(' ')}'
              .toLowerCase()
              .contains(_query)) {
            results.add(
              ListTile(
                leading: const Icon(Icons.search),
                title: Text(page.title),
                subtitle: Text('${notebook.name} / ${section.name}'),
                onTap: () => select(notebook, section, page),
              ),
            );
          }
        }
      }
    }
    return results.isEmpty
        ? const Center(child: Text('No matching pages'))
        : ListView(children: results);
  }

  static const _sectionColors = [
    0xff7854ac,
    0xff2e6b56,
    0xffb64242,
    0xff82602e,
    0xff267da0,
  ];
  static const _inkColors = [
    0xff263f52,
    0xff202020,
    0xffb64242,
    0xff2e6b56,
    0xff7854ac,
  ];
}
