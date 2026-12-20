part of 'tasks.dart';

/// Register once after the root navigator's first frame. Native retains incoming
/// intents until Flutter asks for them, even if the first callback was missed.
class TaskShareReceiver {
  GlobalKey<NavigatorState>? _navigator;
  SettingsStore? _settings;
  bool _running = false;
  bool _requested = false;
  bool get busy => _running;

  void start(GlobalKey<NavigatorState> navigator, SettingsStore settings) {
    _settings?.removeListener(_onSettings);
    _navigator = navigator;
    _settings = settings;
    TaskImages.filesChannel.setMethodCallHandler((call) async {
      if (call.method == 'shareReady') _request();
    });
    _request();
  }

  void dispose() {
    if (_settings == null) return;
    _settings?.removeListener(_onSettings);
    _settings = null;
    _navigator = null;
    TaskImages.filesChannel.setMethodCallHandler(null);
  }

  void _onSettings() {
    if (_settings?.isConfigured != true) return;
    _settings?.removeListener(_onSettings);
    WidgetsBinding.instance.addPostFrameCallback((_) => _request());
  }

  void _request() {
    final settings = _settings;
    if (settings == null) return;
    if (!settings.isConfigured) {
      settings.removeListener(_onSettings);
      settings.addListener(_onSettings);
      return;
    }
    _requested = true;
    if (!_running) unawaited(_drain(TaskStore.of(settings)));
  }

  Future<void> _drain(TaskStore store) async {
    _running = true;
    try {
      while (_requested && _settings == store.settings) {
        _requested = false;
        final owner = store.session;
        if (owner.key.isEmpty) break;
        final draft = await store.images.takeShare();
        if (draft == null) continue;
        _requested = true;
        try {
          final context = _navigator?.currentState?.overlay?.context;
          if (context == null || !context.mounted || owner != store.session) {
            continue;
          }
          if (draft.text.isEmpty &&
              draft.subject.isEmpty &&
              draft.files.isEmpty) {
            _message(context, '无法读取分享内容，请分享文字、图片或 20 MB 以内的 PDF、Word 文档');
            continue;
          }
          await _edit(context, store, share: draft);
        } finally {
          await store.discardDraft(draft.files);
        }
      }
    } catch (_) {
      final context = _navigator?.currentState?.overlay?.context;
      if (context != null && context.mounted) _message(context, '无法读取分享内容');
    } finally {
      _running = false;
      if (_requested) _request();
    }
  }
}

String _shareTitle(TaskShareData? draft) {
  if (draft == null) return '';
  final title = draft.subject.isNotEmpty
      ? draft.subject
      : draft.text.isNotEmpty
      ? draft.text.split('\n').first.trim()
      : draft.files.any(TaskImages.validDocument)
      ? '分享的文档'
      : '分享的图片';
  return title.characters.take(100).toString();
}
