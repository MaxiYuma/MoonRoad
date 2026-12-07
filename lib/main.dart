import 'l10n/strings.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, MethodChannel;

import 'storage/settings_store.dart';
import 'storage/user_data_cleanup.dart';

import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'dart:ui' show AppExitResponse;
import 'dart:io'
    show
        Directory,
        File,
        Platform,
        Process,
        ProcessStartMode,
        exit;
import 'dart:async';
import 'dart:math' as math;

import 'services/tun_metrics.dart';
import 'services/tray_control.dart';
import 'services/update_service.dart';
import 'services/update_download.dart';
import 'ui/desktop_ui_scale.dart';
import 'ui/option_tile.dart';
import 'ui/moonroad_toast.dart';
import 'ui/diagnostic_presentation.dart';
import 'ui/update_release_notes.dart';
import 'core/network_engine.dart';
import 'core/network_performance.dart';
import 'core/windows_service_engine.dart';
import 'core/windows_process_guard.dart';
import 'models/split_rules.dart';
import 'storage/split_store.dart';
import 'split_page.dart';
import 'profiles.dart';
import 'storage/profile_store.dart';
import 'services/subscription_service.dart';
import 'services/subscription_refresh.dart';

// Invoked only for the explicit optional uninstall operation, under the
// interactive account. Do not initialize settings, connect or show the UI.
Future<void> _removeUserData() async {
  final roaming = Platform.environment['APPDATA'];
  if (roaming == null || roaming.isEmpty) {
    throw StateError('APPDATA unavailable');
  }
  removeMoonRoadUserDataAt(Directory(roaming));
}

Future<void> main(List<String> args) async {
  final removeData =
      Platform.isWindows &&
      args.length == 1 &&
      args.single == '--remove-user-data';
  final startupError = WindowsProcessGuard.initialize();
  if (WindowsProcessGuard.alreadyRunning) {
    if (removeData) exit(2);
    WindowsProcessGuard.activateExistingWindow();
    exit(0);
  }
  WidgetsFlutterBinding.ensureInitialized();
  if (startupError != null) {
    if (!removeData) WindowsProcessGuard.showStartupError(tr(startupError));
    exit(1);
  }
  if (removeData) {
    try {
      await _removeUserData();
      exit(0);
    } catch (_) {
      exit(3);
    }
  }
  try {
    final prefs = await SettingsStore.getInstance();
    appLanguage.value = prefs.getString('novalink.language') == 'en'
        ? 'en'
        : 'ru';
    _appearance.value = prefs.getBool('novalink.lightTheme') == true
        ? ThemeMode.light
        : ThemeMode.dark;
  } catch (_) {
    /* Keep the default theme if storage is unavailable. */
  }
  _justUpdated = args.length == 1 && args.single == '--updated';
  _networkValidationMode = args.length == 1 && args.single == '--validate-network-engine';
  _technicalDiagnosticsMode = DiagnosticPresentation.technicalMode(args);
  runApp(const MyApp());
}

const background = Color(0xFF0C101B);
const surface = Color(0xFF161D2C);
const accent = Color(0xFFA9B8FF);
const version = '1.0.1';
bool _justUpdated = false;
bool _networkValidationMode = false;
bool _technicalDiagnosticsMode = false;
final _appearance = ValueNotifier<ThemeMode>(ThemeMode.dark);
const connectedAccent = Color(0xFF79D5BB);

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: _appearance,
    builder: (context, mode, _) => ValueListenableBuilder<String>(
      valueListenable: appLanguage,
      builder: (context, language, _) => MaterialApp(
        locale: Locale(language),
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        title: 'MoonRoad',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: ThemeData(
          tooltipTheme: TooltipThemeData(
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            margin: const EdgeInsets.all(8),
            verticalOffset: 16,
            preferBelow: false,
            waitDuration: const Duration(milliseconds: 500),
            exitDuration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: const Color(0xFFE7EBF7),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFC3CCE0)),
            ),
            textStyle: const TextStyle(color: Color(0xFF182238), fontSize: 12, height: 1.4),
          ),
          useMaterial3: true,
          listTileTheme: const ListTileThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
          brightness: Brightness.light,
          scaffoldBackgroundColor: const Color(0xFFF4F6FC),
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF495FBA),
            brightness: Brightness.light,
            surface: Colors.white,
          ).copyWith(
            primary: const Color(0xFF495FBA),
            onPrimary: Colors.white,
            onSurface: const Color(0xFF182238),
            onSurfaceVariant: const Color(0xFF596780),
            error: const Color(0xFFB53C50),
          ),
        ),
        darkTheme: ThemeData(
          tooltipTheme: TooltipThemeData(
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            margin: const EdgeInsets.all(8),
            verticalOffset: 16,
            preferBelow: false,
            waitDuration: const Duration(milliseconds: 500),
            exitDuration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: const Color(0xFF293249),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF424E69)),
            ),
            textStyle: const TextStyle(color: Color(0xFFE8EDFF), fontSize: 12, height: 1.4),
          ),
          useMaterial3: true,
          listTileTheme: const ListTileThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
          brightness: Brightness.dark,
          scaffoldBackgroundColor: background,
          colorScheme: ColorScheme.fromSeed(
            seedColor: accent,
            brightness: Brightness.dark,
            surface: surface,
          ).copyWith(
            primary: accent,
            onPrimary: const Color(0xFF18213D),
            onSurface: const Color(0xFFE8EDFF),
            onSurfaceVariant: const Color(0xFF9BA8C1),
            error: const Color(0xFFF19BA6),
          ),
        ),
        builder: (context, child) {
          final scale = DesktopUiScale.of(context);
          final content = child ?? const SizedBox.shrink();
          final media = MediaQuery.of(context);
          final theme = Theme.of(context);
          return MediaQuery(
            data: scale == 1.0
                ? media
                : media.copyWith(
                    textScaler: DesktopTextScaler(media.textScaler, scale),
                  ),
            child: Theme(
              data: scale == 1.0
                  ? theme
                  : theme.copyWith(
                      iconTheme: theme.iconTheme.copyWith(
                        size: (theme.iconTheme.size ?? 24.0) * scale,
                      ),
                      listTileTheme: theme.listTileTheme.copyWith(
                        minVerticalPadding:
                            (theme.listTileTheme.minVerticalPadding ?? 8.0) *
                            scale,
                      ),
                    ),
              child: content,
            ),
          );
        },
        home: const _BrandLaunch(child: MoonRoadHome()),
      ),
    ),
  );
}

// A local, non-network startup overlay. Home initializes behind it.
class _BrandLaunch extends StatefulWidget {
  const _BrandLaunch({required this.child});
  final Widget child;

  @override
  State<_BrandLaunch> createState() => _BrandLaunchState();
}

class _BrandLaunchState extends State<_BrandLaunch> {
  bool _visible = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(excluding: _visible, child: widget.child),
        if (_visible)
          Positioned.fill(
            child: AbsorbPointer(
              child: Material(
                color: const Color(0xFF0C101B),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 800;
                    return Center(
                      child: wide
                          ? Image.asset(
                              'assets/branding/splash.jpg',
                              width: constraints.maxWidth,
                              height: constraints.maxHeight,
                              fit: BoxFit.contain,
                              semanticLabel: 'MoonRoad',
                              errorBuilder: (_, _, _) => _compact(),
                            )
                          : _compact(),
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _compact() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset(
        'assets/branding/app_icon.png',
        width: 180,
        height: 180,
        errorBuilder: (_, _, _) =>
            const Icon(Icons.hub_outlined, size: 100, color: accent),
      ),
      const SizedBox(height: 22),
      const Text(
        'MoonRoad',
        style: TextStyle(
          color: Colors.white,
          fontSize: 34,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

class MoonRoadHome extends StatefulWidget {
  const MoonRoadHome({super.key});
  @override
  State<MoonRoadHome> createState() => _MoonRoadHomeState();
}

class _MoonRoadHomeState extends State<MoonRoadHome>
    with WindowListener, TrayListener {
  double get _uiScale => DesktopUiScale.of(context);
  double _scaled(double value) => value * _uiScale;
  bool get _light => Theme.of(context).brightness == Brightness.light;
  Color get _surface => _light ? Colors.white : surface;
  Color get _accent => _light ? const Color(0xFF495FBA) : accent;
  Color get _connected => _light ? const Color(0xFF167A60) : connectedAccent;
  Color get _muted => _light ? const Color(0xFF596780) : const Color(0xFF9BA8C1);
  Color get _subtle => _light ? const Color(0xFF596780) : const Color(0xFF8A96AE);
  Color get _navIndicator =>
      _light ? const Color(0xFFDCE3FF) : const Color(0xFF303A59);
  bool _trayReady = false;
  bool _trayIconUpdating = false;
  String _appliedTrayIcon = 'assets/branding/tray_icon.ico';

  String get _desiredTrayIcon => 'assets/branding/tray_icon.ico';

  Future<void> _syncTrayIcon() async {
    if (!_trayReady || _exiting || _trayIconUpdating) return;
    _trayIconUpdating = true;
    try {
      while (mounted && _trayReady && !_exiting) {
        final next = _desiredTrayIcon;
        if (next == _appliedTrayIcon) break;
        await trayManager.setIcon(next);
        _appliedTrayIcon = next;
      }
    } catch (_) {
      // A cosmetic tray failure must not change the VPN state.
    } finally {
      _trayIconUpdating = false;
    }
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (_trayReady) unawaited(_syncTrayIcon());
  }

  bool _warned = false;
  bool _closingToTray = false;
  bool _exiting = false;
  bool _exitAfterConnection = false;
  bool _savingTheme = false;
  bool _startupReady = false;
  bool _startupPrefsReady = false;
  bool _startupSaving = false;
  bool _autoConnect = false;
  bool _startHidden = false;
  static const _updateNoticeChannel = MethodChannel('moonroad/update_notice');
  static const _lastNoticeKey = 'novalink.lastUpdateNotice';
  Timer? _updateCheckTimer;
  String? _shownUpdateNotice;
  bool _checkingUpdates = false;
  UpdateResult? _updateResult;
  bool _autoCheckUpdates = true;
  bool _updatePrefsReady = false;
  bool _savingUpdatePrefs = false;
  bool _updateDialog = false;
  bool _installingUpdate = false;
  bool _downloadingUpdate = false;
  double _downloadProgress = 0;
  String? _updateError;
  UpdateDownload? _download;

  Future<void> _loadUpdatePreference() async {
    try {
      final prefs = await SettingsStore.getInstance();
      if (!mounted) return;
      setState(() {
        _autoCheckUpdates = prefs.getBool('novalink.autoCheckUpdates') ?? true;
        _updatePrefsReady = true;
      });
    } catch (_) { /* Manual checking remains available. */ }
  }

  Future<void> _setAutoCheckUpdates(bool value) async {
    if (_savingUpdatePrefs || !_updatePrefsReady || _exiting) return;
    setState(() => _savingUpdatePrefs = true);
    try {
      final prefs = await SettingsStore.getInstance();
      if (!await prefs.setBool('novalink.autoCheckUpdates', value)) {
        throw StateError('Preference not saved');
      }
      if (mounted) {
        setState(() => _autoCheckUpdates = value);
        if (!value && Platform.isWindows) {
          try { await _updateNoticeChannel.invokeMethod<void>('cancel'); } catch (_) {}
        }
      }
    } catch (_) {
      if (mounted) notify('Не удалось сохранить настройку запуска.', kind: MoonRoadToastKind.error);
    } finally {
      if (mounted) setState(() => _savingUpdatePrefs = false);
    }
    if (mounted && value && _autoCheckUpdates && !_exiting) {
      unawaited(_checkUpdates(automatic: true));
    }
  }

  bool get _canInstallUpdate => _startupReady && storageReady && !busy && !_refreshingSubscriptions &&
      !connecting && !_checkingTun && !_measuring && !_exiting &&
      !_exitAfterConnection && !_closingToTray && !_trayPanelActing &&
      !_savingLanguage && !_savingTheme && !_startupSaving && !_savingUpdatePrefs &&
      serviceEngine != null;

  Future<void> _showReleaseNotes() async {
    final result = _updateResult;
    if (result == null || !mounted) return;
    final notes = localizedReleaseNotes(result.notes, appLanguage.value);
    await showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: Text(tr('Что нового?')),
      content: SizedBox(width: 440, child: SingleChildScrollView(
        child: UpdateReleaseNotes(notes: notes.isEmpty ? tr('Описание обновления отсутствует.') : notes),
      )),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Понятно')))],
    ));
  }

  Future<void> _startUpdate() async {
    final asset = _updateResult?.asset;
    final target = _updateResult?.version;
    if (asset == null || target == null || _checkingUpdates || _updateDialog || _downloadingUpdate ||
        _installingUpdate || !_canInstallUpdate) return;
    _updateDialog = true;
    final notes = localizedReleaseNotes(_updateResult!.notes, appLanguage.value);
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(tr('Обновление MoonRoad')),
      scrollable: true,
      content: SizedBox(width: 440, child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$version → $target'),
          const Divider(),
          Text(tr('Что нового?'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 168),
            child: SingleChildScrollView(child: UpdateReleaseNotes(
              notes: notes.isEmpty ? tr('Описание обновления отсутствует.') : notes,
            )),
          ),
          const Divider(),
          Text(tr('MoonRoad скачает проверенный установщик и закроется. VPN будет отключён. Подтвердите установку в открывшемся окне; профили и настройки сохраняются при обновлении.')),
        ],
      )),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('Отмена'))),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Обновить'))),
      ],
    ));
    _updateDialog = false;
    if (confirmed != true || !mounted || !_canInstallUpdate) return;
    final download = UpdateDownload();
    _download = download;
    setState(() {
      _downloadingUpdate = true;
      _downloadProgress = 0;
      _updateError = null;
    });
    DownloadedUpdate? downloaded;
    var launched = false;
    try {
      downloaded = await download.run(asset, (received, total) {
        if (!mounted || _exiting) return;
        final progress = received / total;
        if (progress == 1 || progress - _downloadProgress >= 0.005) {
          setState(() => _downloadProgress = progress);
        }
      });
      if (!mounted || _exiting) return;
      if (!_canInstallUpdate) {
        setState(() => _updateError = 'Дождитесь завершения текущей операции и повторите обновление.');
        return;
      }
      // Same shutdown gate as tray exit. Lock profile/connection operations
      // before yielding. The service must explicitly confirm disconnection.
      setState(() {
        _downloadingUpdate = false;
        _installingUpdate = true;
        _exiting = true;
        _disconnectingUi = true;
        connecting = true;
      });
      await _hideTrayPanel();
      try {
        await engine.disconnect();
        _stopMetrics();
      } catch (_) {
        _updateError = 'Не удалось корректно завершить VPN. Проверьте диагностику.';
        return;
      }
      // Preserve internet provenance for Windows security checks. Do not
      // suppress UAC or bypass SmartScreen for unsigned releases.
      await File('${downloaded.file.path}:Zone.Identifier').writeAsString(
        '[ZoneTransfer]\r\nZoneId=3\r\nHostUrl=${asset.url}\r\n', flush: true);
      if (!WindowsProcessGuard.lockUpdateFile(downloaded.file.path) || !await downloaded.verify()) {
        _updateError = 'Проверка целостности установщика не пройдена.';
        return;
      }
      final result = await WindowsProcessGuard.launchUpdate(downloaded.file.path, appLanguage.value);
      if (result != UpdateLaunchResult.started) {
        _updateError = result == UpdateLaunchResult.cancelled
            ? 'Установка обновления отменена.' : 'Не удалось подготовить установку. Повторите попытку.';
        return;
      }
      // The process guard already committed the token-bound marker. The limited
      // setup wrapper waits for this process to exit before opening the wizard.
      launched = true;
      try { await trayManager.destroy().timeout(const Duration(seconds: 3)); } catch (_) {}
      exit(0);
    } on UpdateCancelled {
      _updateError = 'Загрузка обновления отменена.';
    } catch (_) {
      _updateError = 'Не удалось скачать или проверить обновление. Повторите позже.';
    } finally {
      if (!launched) WindowsProcessGuard.unlockUpdateFile();
      _download = null;
      if (mounted && !launched) {
        // Restore controls before deleting temporary files; cleanup must not
        // keep the user trapped in the installation state.
        setState(() {
          if (_installingUpdate) {
            _exiting = false;
            connecting = false;
            _disconnectingUi = false;
          }
          _downloadingUpdate = false;
          _installingUpdate = false;
        });
      }
      if (!launched && downloaded != null) unawaited(downloaded.remove());
    }
  }


  bool get _mayNotifyUpdate => mounted && !_exiting && _autoCheckUpdates &&
      !_savingUpdatePrefs && !_downloadingUpdate && !_installingUpdate && !_updateDialog;

  Future<void> _notifyAutomaticUpdate(UpdateResult result) async {
    final release = result.version;
    if (release == null || !_mayNotifyUpdate) return;
    try {
      final prefs = await SettingsStore.getInstance();
      if (!_mayNotifyUpdate || !shouldNotifyUpdate(release,
          [_shownUpdateNotice, prefs.getString(_lastNoticeKey)])) return;
      final hidden = Platform.isWindows &&
          (!await windowManager.isVisible() || await windowManager.isMinimized());
      if (!mounted || !_mayNotifyUpdate) return;
      if (hidden) {
        // Never enqueue a snackbar behind a hidden window. On native failure
        // retry at the next automatic check; OS policy controls actual display.
        if (!_trayReady) return;
        final accepted = await _updateNoticeChannel.invokeMethod<bool>('show', {
          'title': tr('Доступна новая версия'),
          'body': 'MoonRoad $release',
        });
        if (accepted != true) return;
      } else {
        // A routed settings page has its own notice area. Do not mark an
        // unseen update as notified; retry on the next automatic check.
        if (ModalRoute.of(context)?.isCurrent == false) return;
        _toast.show(_updateMessage(result),
          actionLabel: tr('Обновления'),
          onAction: () { if (mounted && !_exiting) navigate(3); });
      }
      _shownUpdateNotice = release;
      // A settings-write failure must not undo in-session deduplication.
      try { await prefs.setString(_lastNoticeKey, release); } catch (_) {}
    } catch (_) { /* Manual checks still work; a failed notice can be retried. */ }
  }

  Future<void> _checkUpdates({bool automatic = false}) async {
    if (automatic && (!_updatePrefsReady || !_autoCheckUpdates)) return;
    if (_checkingUpdates || _downloadingUpdate || _installingUpdate || _updateDialog || _exiting || !mounted) {
      return;
    }
    setState(() {
      _checkingUpdates = true;
      _updateResult = null;
      _updateError = null;
    });
    try {
      final result = await const UpdateService().check(version);
      if (!mounted || _exiting) return;
      setState(() => _updateResult = result);
      if (automatic && result.status == UpdateStatus.available) {
        await _notifyAutomaticUpdate(result);
      }
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  String _updateMessage(UpdateResult result) => switch (result.status) {
    UpdateStatus.notConfigured => tr('Источник обновлений ещё не настроен.'),
    UpdateStatus.current => tr('У вас установлена актуальная версия'),
    UpdateStatus.available => '${tr('Доступна новая версия')} ${result.version}.',
    UpdateStatus.unavailable => tr('Релизы пока недоступны.'),
    UpdateStatus.rateLimited => tr('Превышен лимит запросов. Повторите позже.'),
    UpdateStatus.failed => tr(
      'Не удалось проверить обновления. Повторите позже.',
    ),
  };

  Widget _updateCard() => Card(
    color: _surface,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        _scaled(16),
        _scaled(12),
        _scaled(16),
        _scaled(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.refresh, color: _accent),
              SizedBox(width: _scaled(16)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Обновления')),
                    Text(
                      tr('Версия $version'),
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: _scaled(8)),
          OutlinedButton(
            onPressed: _checkingUpdates || _downloadingUpdate || _installingUpdate || _exiting ? null : () => _checkUpdates(),
            child: Text(
              tr(
                _checkingUpdates
                    ? 'Проверка обновлений…'
                    : 'Проверить обновления',
              ),
            ),
          ),
          SizedBox(height: _scaled(12)),
          MoonRoadOptionTile(
            key: const Key('autoUpdateOption'),
            contentPadding: EdgeInsets.symmetric(horizontal: _scaled(12), vertical: _scaled(4)),
            title: Text(tr('Автоматически проверять обновления')),
            subtitle: Text(tr('Проверять при запуске MoonRoad и каждые 6 часов.')),
            value: _autoCheckUpdates,
            onChanged: _updatePrefsReady && !_savingUpdatePrefs && !_exiting ? _setAutoCheckUpdates : null,
          ),
          if (_checkingUpdates) const LinearProgressIndicator(),
          if (_updateResult != null) ...[
            SizedBox(height: _scaled(8)),
            Text(
              _updateMessage(_updateResult!),
              style: TextStyle(color: _muted),
            ),
            if (_updateResult!.status == UpdateStatus.available) ...[
              if (_downloadingUpdate) ...[
                SizedBox(height: _scaled(8)),
                Text(tr('Загрузка обновления…')),
                LinearProgressIndicator(value: _downloadProgress),
                Row(children: [
                  Expanded(child: Text('${formatBytes(_downloadProgress * _updateResult!.asset!.size)} / ${formatBytes(_updateResult!.asset!.size)}', style: TextStyle(color: _muted))),
                  Text('${(_downloadProgress * 100).floor()}%'),
                ]),
                OutlinedButton(onPressed: () => _download?.cancel(), child: Text(tr('Отменить загрузку'))),
              ] else if (_installingUpdate) ...[
                Text(tr('Подготовка к установке…')),
                const LinearProgressIndicator(),
              ] else ...[
                FilledButton(onPressed: _updateResult!.asset != null && !_checkingUpdates && _canInstallUpdate ? _startUpdate : null,
                  child: Text(tr('Обновить'))),
                if (_updateResult!.asset == null)
                  Text(tr('Установщик или контрольная сумма недоступны.')),
                if (_updateResult!.asset == null)
                  TextButton(onPressed: _showReleaseNotes, child: Text(tr('Что нового?'))),
              ],
            ],
          ],
          if (_updateError != null) Text(tr(_updateError!), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
    ),
  );

  static const _autoConnectKey = 'novalink.autoConnect';
  static const _startHiddenKey = 'novalink.startHidden';

  Future<void> _loadStartupPreferences() async {
    try {
      final prefs = await SettingsStore.getInstance();
      if (!mounted) return;
      setState(() {
        _autoConnect = prefs.getBool(_autoConnectKey) ?? false;
        _startHidden = prefs.getBool(_startHiddenKey) ?? false;
        _startupPrefsReady = true;
      });
    } catch (_) {
      if (mounted) notify('Не удалось загрузить настройки запуска.', kind: MoonRoadToastKind.error);
    }
  }

  Future<void> _setStartupPreference(String key, bool value) async {
    if (!_startupReady || !_startupPrefsReady || _startupSaving) return;
    setState(() => _startupSaving = true);
    try {
      final prefs = await SettingsStore.getInstance();
      if (!await prefs.setBool(key, value)) {
        throw StateError('Preference not saved');
      }
      if (!mounted) return;
      setState(() {
        if (key == _autoConnectKey) _autoConnect = value;
        if (key == _startHiddenKey) _startHidden = value;
      });
    } catch (_) {
      if (mounted) notify('Не удалось сохранить настройку запуска.', kind: MoonRoadToastKind.error);
    } finally {
      if (mounted) setState(() => _startupSaving = false);
    }
  }

  Future<void> _finishStartup(Future<void> loading) async {
    try {
      if (!Platform.isWindows) return;
      await Future.wait<void>([
        _loadStartupPreferences(),
        _loadUpdatePreference(),
        _initTray(),
        loading,
      ]);
      if (!mounted || _exiting || !_startupPrefsReady || !storageReady) return;
      // Use the normal connection path, with all conflict and route checks.
      final service = serviceEngine;
      if (service != null) await service.refresh();
      if (!mounted || _exiting || (service?.needsAttention ?? false)) return;
      if (_autoConnect && !_justUpdated && !_networkValidationMode) {
        if (snapshot.selected == null) {
          navigate(1);
          notify('Для автоподключения выберите профиль VPN.');
          return;
        }
        if (!engine.running && !connecting && !busy && !_measuring) {
          await connect(automatic: true);
        }
        if (!mounted || !engine.running || connectionMessage.isNotEmpty) return;
      }
      if (_startHidden && !_justUpdated && !_networkValidationMode &&
          _trayReady &&
          !_exiting &&
          !_closingToTray &&
          !busy &&
          !connecting &&
          mounted) {
        // No confirmation on explicit startup preference; manual close still warns.
        try {
          await windowManager.hide();
        } catch (_) {
          await _restoreWindow();
        }
      }
    } catch (_) {
      if (mounted) {
        await _restoreWindow();
        if (mounted) notify('Не удалось завершить автоматический запуск.', kind: MoonRoadToastKind.error);
      }
    } finally {
      if (mounted) {
        setState(() => _startupReady = true);
        if (_justUpdated && storageReady && !(serviceEngine?.needsAttention ?? true)) {
          _justUpdated = false;
          await _restoreWindow();
          if (mounted) notify('Обновление MoonRoad завершено.');
        }
        if (Platform.isWindows && !_exiting) {
          _updateCheckTimer ??= Timer.periodic(const Duration(hours: 6), (_) {
            if (mounted && !_exiting && _updatePrefsReady && _autoCheckUpdates) {
              unawaited(_checkUpdates(automatic: true));
            }
          });
        }
        if (_updatePrefsReady && _autoCheckUpdates && !_exiting) {
          unawaited(_checkUpdates(automatic: true));
        }
      }
    }
  }

  Future<void> _setTheme(bool light) async {
    if (_savingTheme) return;
    setState(() => _savingTheme = true);
    try {
      final prefs = await SettingsStore.getInstance();
      if (!await prefs.setBool('novalink.lightTheme', light)) {
        throw StateError('Preference not saved');
      }
      if (!mounted) return;
      _appearance.value = light ? ThemeMode.light : ThemeMode.dark;
      WindowsProcessGuard.setCaptionTheme(!light);
    } catch (_) {
      notify('Не удалось сохранить тему.', kind: MoonRoadToastKind.error);
    } finally {
      if (mounted) setState(() => _savingTheme = false);
    }
  }

  Future<void> _updateTrayMenu() async {
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: 'open', label: tr('Открыть MoonRoad')),
          MenuItem.separator(),
          MenuItem(key: 'exit', label: tr('Выйти из MoonRoad')),
        ],
      ),
    );
  }

  bool _savingLanguage = false;

  Future<void> _setLanguage(String language) async {
    if (_savingLanguage ||
        language == appLanguage.value ||
        (language != 'ru' && language != 'en')) {
      return;
    }
    setState(() => _savingLanguage = true);
    try {
      final prefs = await SettingsStore.getInstance();
      if (!await prefs.setString('novalink.language', language)) {
        throw StateError('Preference not saved');
      }
      if (!mounted) return;
      appLanguage.value = language;
      if (_trayReady) {
        try {
          await _updateTrayMenu();
        } catch (_) {
          if (mounted) notify('Не удалось обновить меню трея.', kind: MoonRoadToastKind.error);
        }
      }
    } catch (_) {
      if (mounted) notify('Не удалось сохранить язык.', kind: MoonRoadToastKind.error);
    } finally {
      if (mounted) setState(() => _savingLanguage = false);
    }
  }

  Future<void> _initTray() async {
    if (!Platform.isWindows) return;
    try {
      await windowManager.ensureInitialized();
      // The plugin handles WM_GETMINMAXINFO on Windows; keep the runner's
      // existing minimum outer window dimensions in logical pixels.
      const minimum = Size(440, 720);
      await windowManager.setMinimumSize(minimum);
      if (!await windowManager.isMaximized() &&
          !await windowManager.isMinimized()) {
        final current = await windowManager.getSize();
        if (current.width < minimum.width || current.height < minimum.height) {
          await windowManager.setSize(
            Size(
              math.max(current.width, minimum.width),
              math.max(current.height, minimum.height),
            ),
          );
        }
      }
      if (!mounted) return;
      windowManager.addListener(this);
      trayManager.addListener(this);
      await trayManager.setIcon('assets/branding/tray_icon.ico');
      _appliedTrayIcon = 'assets/branding/tray_icon.ico';
      await trayManager.setToolTip('MoonRoad');
      _updateNoticeChannel.setMethodCallHandler((call) async {
        if (call.method == 'openUpdates' && mounted && !_exiting) {
          await _restoreWindow();
          if (mounted && !_exiting) navigate(3);
        }
      });
      await _updateTrayMenu();
      if (!mounted) return;
      // Never hide a window until its tray icon and menu are ready.
      setState(() => _trayReady = true);
      await windowManager.setPreventClose(true);
      if (mounted) WindowsProcessGuard.setCaptionTheme(!_light);
    } catch (_) {
      if (mounted) setState(() => _trayReady = false);
      try {
        await windowManager.setPreventClose(false);
      } catch (_) {}
      try {
        await trayManager.destroy();
      } catch (_) {}
      if (mounted) {
        notify('Системный трей недоступен. Обычное закрытие сохранено.');
      }
    }
  }

  Future<void> _restoreWindow() async {
    await _hideTrayPanel();
    try {
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {
      WindowsProcessGuard.restoreOwnWindow();
    }
  }

  @override
  void onWindowClose() {
    unawaited(_hideToTray());
  }

  Future<void> _hideToTray() async {
    if (!_trayReady || _closingToTray || _exiting || !mounted) return;
    _closingToTray = true;
    try {
      // Ignore late duplicate close events after the window is hidden.
      if (!await windowManager.isVisible() || !mounted) return;
      if (!_warned) {
        SettingsStore? prefs;
        try {
          prefs = await SettingsStore.getInstance();
        } catch (_) {
          // A preference read failure must not suppress the warning.
        }
        if (!mounted || _exiting) return;
        if (prefs?.getBool('novalink.skipTrayWarning') != true) {
          var skipWarning = false;
          final confirmed = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (d) => StatefulBuilder(
              builder: (context, setDialogState) => AlertDialog(
                scrollable: true,
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 36),
                title: Text(tr('Сворачивание в трей')),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr(
                        'MoonRoad продолжит работать в фоновом режиме, '
                        'сохраняя VPN-соединение.\n\n'
                        'Для восстановления окна или полного выхода '
                        'используйте значок приложения в системном трее.',
                      ),
                    ),
                    const SizedBox(height: 12),
                    MoonRoadOptionTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      checkbox: true,
                      title: Text(tr('Больше не показывать')),
                      value: skipWarning,
                      onChanged: (value) =>
                          setDialogState(() => skipWarning = value),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(d, false),
                    child: Text(tr('Отмена')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(d, true),
                    child: Text(tr('Свернуть')),
                  ),
                ],
              ),
            ),
          );
          if (confirmed != true || !mounted || _exiting) return;
          if (skipWarning) {
            try {
              final store = prefs ?? await SettingsStore.getInstance();
              if (!await store.setBool('novalink.skipTrayWarning', true)) {
                throw StateError('Preference not saved');
              }
            } catch (_) {
              if (mounted) {
                notify('Не удалось сохранить настройку сворачивания.', kind: MoonRoadToastKind.error);
              }
              return;
            }
          }
        }
      }
      if (!mounted || _exiting) return;
      await windowManager.hide();
      _warned = true;
    } catch (_) {
      await _restoreWindow();
      if (mounted) notify('Не удалось свернуть MoonRoad в трей.', kind: MoonRoadToastKind.error);
    } finally {
      _closingToTray = false;
    }
  }

  @override
  void onTrayIconMouseDown() {
    if (!_exiting) unawaited(_restoreWindow());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(_showTrayMenu());
  }

  static const _trayPanelChannel = MethodChannel('moonroad/tray_panel');
  Timer? _trayPanelTimer;
  bool _trayPanelVisible = false;
  bool _trayPanelOpening = false;
  bool _trayPanelUpdating = false;
  bool _trayPanelActing = false;
  int _trayPanelGeneration = 0;
  final _trayProfileChoices = TrayProfileChoices();

  bool get _canTrayEdit =>
      _startupReady &&
      storageReady &&
      !busy &&
      !_refreshingSubscriptions &&
      !_localEditsBlocked &&
      !_measuring &&
      !_exiting &&
      !_closingToTray &&
      !_trayPanelActing;

  bool get _canTrayToggle =>
      _startupReady &&
      storageReady &&
      !busy &&
      !connecting &&
      !_measuring &&
      !_exiting &&
      !_closingToTray &&
      !_serviceMissing &&
      (_needsDisconnect ||
          _serviceAttention ||
          (snapshot.selected != null && !splitRules.emptyInclude));

  Map<String, Object> _trayPanelSnapshot() {
    final running = engine.running;
    final healthy = running && !connecting && connectionMessage.isEmpty;
    final english = appLanguage.value == 'en';
    final status = connecting
        ? _connectionActionLabel
        : running
        ? (healthy ? 'Подключено' : 'Проверьте туннель')
        : _serviceAttention
        ? _idleServiceLabel
        : 'Не подключено';
    final mode = !splitRules.enabled
        ? 'Полный туннель'
        : '${splitRules.mode == SplitMode.include ? "Только выбранные" : "Исключения"} · ${splitRules.ruleCount} правил';
    return <String, Object>{
      'light': _appearance.value == ThemeMode.light,
      'running': running,
      'healthy': healthy,
      'attention': connectionMessage.isNotEmpty && !connecting &&
          !_serviceMissing && !(serviceEngine?.uncertainWithoutSession ?? false),
      'canToggle': _canTrayToggle && !_trayPanelActing,
      'canEdit': _canTrayEdit,
      ..._trayProfileChoices.snapshot(
        snapshot.profiles,
        snapshot.selectedLink,
        displayName: profileDisplayName,
      ),
      'routingMode': trayRoutingMode(splitRules),
      'chooseProfile': tr('Выбрать профиль'),
      'chooseMode': tr('Режим работы'),
      'back': tr('Назад'),
      'previousPage': english ? 'Previous' : 'Назад',
      'nextPage': english ? 'Next' : 'Далее',
      'fullMode': tr('Полный туннель'),
      'includeMode': tr('Только выбранные'),
      'excludeMode': tr('Исключения'),
      'locked': tr(_rulesLockedMessage),
      'noRules': splitRules.ruleCount == 0
          ? (english
                ? 'Selected-only mode requires at least one rule.'
                : 'Для режима «Только выбранные» необходимо хотя бы одно правило.')
          : '',
      'saving': english ? 'Saving…' : 'Сохранение…',
      // Exit stays actionable even when another operation temporarily blocks shutdown.
      'canExit': !_exiting,
      'status': tr(status),
      'profile': _displayedProfile == null
          ? tr('Нет выбранного профиля')
          : profileDisplayName(_displayedProfile!),
      'detail': healthy ? tr('Подключение активно') : tr(status),
      'duration': running ? tr('Время: $_elapsed') : '—',
      'receivedLabel': tr('Получено'),
      'sentLabel': tr('Отправлено'),
      'received': running ? tr(_receivedLabel) : '—',
      'sent': running ? tr(_sentLabel) : '—',
      'modeLabel': tr('Раздельное туннелирование'),
      'mode': tr(mode),
      'open': tr('Открыть MoonRoad'),
      'toggle': running
          ? (english ? 'Disconnect VPN' : 'Отключить VPN')
          : (english ? 'Connect VPN' : 'Подключить VPN'),
      'exit': tr('Выйти из MoonRoad'),
    };
  }

  void _stopTrayPanelUpdates() {
    _trayPanelGeneration++;
    _trayPanelVisible = false;
    _trayPanelTimer?.cancel();
    _trayPanelTimer = null;
  }

  Future<void> _hideTrayPanel() async {
    _stopTrayPanelUpdates();
    if (!Platform.isWindows) return;
    try {
      await _trayPanelChannel.invokeMethod<bool>('hide');
    } catch (_) {
      // Native tray panel is optional; the standard menu remains available.
    }
  }

  Future<void> _refreshTrayPanel(int generation) async {
    if (!mounted ||
        !_trayPanelVisible ||
        _trayPanelUpdating ||
        generation != _trayPanelGeneration) {
      return;
    }
    _trayPanelUpdating = true;
    try {
      final visible = await _trayPanelChannel.invokeMethod<bool>(
        'update',
        _trayPanelSnapshot(),
      );
      if (visible != true && generation == _trayPanelGeneration) {
        _stopTrayPanelUpdates();
      }
    } catch (_) {
      if (generation == _trayPanelGeneration) {
        await _hideTrayPanel();
      }
    } finally {
      _trayPanelUpdating = false;
    }
  }

  Future<void> _traySelection(String action) async {
    final generation = _trayPanelGeneration;
    if (!mounted || !_trayPanelVisible || _trayPanelActing) return;
    final allowed = _canTrayEdit && _localEditsAllowedNow;
    _trayPanelActing = true;
    var failed = !allowed;
    try {
      if (allowed && action.startsWith('profile:')) {
        final profile = _trayProfileChoices.resolve(
          action.substring('profile:'.length),
          snapshot.profiles,
        );
        if (profile == null) {
          failed = true;
        } else if (snapshot.selectedLink != profile.link) {
          await select(profile);
          failed = !mounted || snapshot.selectedLink != profile.link;
        }
      } else if (allowed && action.startsWith('mode:')) {
        final next = trayRoutingSelection(
          splitRules,
          action.substring('mode:'.length),
        );
        if (next == null) {
          failed = true;
        } else if (!identical(next, splitRules)) {
          setState(() => busy = true);
          try {
            if (!_localEditsAllowedNow) throw StateError('Service state changed');
            await splitStore.save(next);
            if (mounted) setState(() => splitRules = next);
          } finally {
            if (mounted) setState(() => busy = false);
          }
        }
      }
    } catch (_) {
      failed = true;
    } finally {
      _trayPanelActing = false;
      if (mounted && _trayPanelVisible && generation == _trayPanelGeneration) {
        try {
          await _trayPanelChannel.invokeMethod<bool>(
            'selectionDone',
            _trayPanelSnapshot(),
          );
        } catch (_) {
          await _hideTrayPanel();
        }
      }
    }
    if (failed && mounted && !_exiting) {
      await _restoreWindow();
      if (mounted) notify('Не удалось сохранить данные. Попробуйте повторить.', kind: MoonRoadToastKind.error);
    }
  }

  Future<void> _trayPanelEvent(String? action) async {
    if (action != null &&
        (action.startsWith('profile:') || action.startsWith('mode:'))) {
      await _traySelection(action);
      return;
    }
    _stopTrayPanelUpdates();
    if (!mounted || _exiting || _trayPanelActing || action == 'closed') {
      return;
    }
    _trayPanelActing = true;
    try {
      if (action == 'open') {
        await _restoreWindow();
      } else if (action == 'exit') {
        await _exitFromTray();
      } else if ((action == 'connect' || action == 'disconnect') &&
          _canTrayToggle &&
          (_serviceAttention || engine.running == (action == 'disconnect'))) {
        await connect(fromTray: true, requestedDisconnect: action == 'disconnect');
      }
    } finally {
      _trayPanelActing = false;
    }
  }

  Future<void> _showTrayMenu() async {
    if (!mounted ||
        !_trayReady ||
        _exiting ||
        _trayPanelOpening ||
        _trayPanelActing) {
      return;
    }
    _trayPanelOpening = true;
    try {
      if (_trayPanelVisible) {
        await _hideTrayPanel();
        return;
      }
      _trayPanelChannel.setMethodCallHandler((call) async {
        if (call.method == 'event' && call.arguments is String) {
          unawaited(_trayPanelEvent(call.arguments as String));
        }
      });
      _trayProfileChoices.reset();
      final generation = ++_trayPanelGeneration;
      _trayPanelVisible = true;
      final shown = await _trayPanelChannel.invokeMethod<bool>(
        'show',
        _trayPanelSnapshot(),
      );
      if (generation != _trayPanelGeneration || !mounted) return;
      if (shown != true) {
        await _hideTrayPanel();
        await trayManager.popUpContextMenu();
        return;
      }
      _trayPanelTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        unawaited(_refreshTrayPanel(generation));
      });
    } catch (_) {
      await _hideTrayPanel();
      try {
        await trayManager.popUpContextMenu();
      } catch (_) {
        await _restoreWindow();
      }
    } finally {
      _trayPanelOpening = false;
    }
  }

  @override
  void onTrayMenuItemClick(MenuItem item) {
    if (item.key == 'open' && !_exiting) unawaited(_restoreWindow());
    if (item.key == 'exit') unawaited(_exitFromTray());
  }

  Future<void> _exitFromTray() async {
    if (_exiting || !mounted) {
      return;
    }
    if (_validationRunning) {
      _validationStop = true;
      await _restoreWindow();
      if (mounted) notify('Проверка остановится после текущего цикла.');
      return;
    }
    // The service processes connection commands serially. Do not abandon
    // an in-flight IPC call or kill the UI while the service may be connected.
    if (connecting && serviceEngine != null) {
      _exitAfterConnection = true;
      serviceEngine?.cancelReadyWait();
      await _restoreWindow();
      if (mounted && _exitAfterConnection && !_exiting) {
        notify('Выход после завершения операции VPN.');
      }
      return;
    }
    if (_closingToTray ||
        _downloadingUpdate || _installingUpdate || _savingUpdatePrefs ||
        connecting ||
        busy || _refreshingSubscriptions ||
        _savingTheme ||
        _savingLanguage ||
        _startupSaving) {
      await _restoreWindow();
      if (mounted) {
        notify('Дождитесь завершения текущей операции.');
      }
      return;
    }
    _exiting = true;
    // Lock connection and profile operations before yielding to the native panel.
    setState(() {
      _disconnectingUi = true;
      connecting = true;
    });
    await _hideTrayPanel();
    try {
      // A confirmed absent service cannot accept DISCONNECT. This is only
      // a UI exit, not a confirmation that Windows networking is clean.
      if (!(serviceEngine?.canEditOffline ?? false)) await engine.disconnect();
      _stopMetrics();
    } catch (_) {
      final service = serviceEngine;
      await _restoreWindow();
      if (!mounted) return;
      // The service owns the tunnel and continues recovery independently.
      // A failed disconnect must not trap the UI. Explicit confirmation is
      // required; UI-only exit never represents a successful VPN shutdown.
      final allowUiOnly = service != null;
      final approved = allowUiOnly && (await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(tr('Закрыть только приложение?')),
          content: Text(tr('Состояние VPN неизвестно. Закрытие окна не отключит службу или другой VPN.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Отмена'))),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Закрыть приложение'))),
          ],
        ),
      ) == true);
      if (!approved) {
        _exiting = false;
        if (mounted) setState(() {
          connecting = false;
          _disconnectingUi = false;
        });
        notify('Не удалось корректно завершить VPN. Проверьте диагностику.', kind: MoonRoadToastKind.error);
        return;
      }
      _stopMetrics();
    }
    try {
      await trayManager.destroy().timeout(const Duration(seconds: 3));
    } catch (_) {}
    exit(0); // UI exit; Job Object is retained until exit.
  }

  final store = ProfileStore();
  final splitStore = SplitStore();
  SplitRules splitRules = SplitRules();
  final subscriptions = SubscriptionService();
  ProfileSnapshot snapshot = ProfileSnapshot([], null);
  int page = 0;
  bool busy = true;
  bool _refreshingSubscriptions = false;
  final _toast = MoonRoadToast();
  MoonRoadProfile? _sessionProfile;
  MoonRoadProfile? get _displayedProfile =>
      (engine.running || connecting || _needsDisconnect)
          ? _sessionProfile ?? snapshot.selected : snapshot.selected;
  bool get _pendingProfileChange => _sessionProfile != null &&
      (engine.running || connecting || _needsDisconnect) &&
      _sessionProfile!.link != snapshot.selectedLink;
  bool get _canRefreshSubscriptions => mounted && _startupReady && storageReady &&
      !busy && !_refreshingSubscriptions && !_exiting && !_exitAfterConnection &&
      !_installingUpdate && !_downloadingUpdate && !_validationRunning &&
      !_trayPanelActing && !_closingToTray;
  bool storageReady = false;
  final WindowsXrayEngine engine =
      WindowsServiceEngine.enabled && Platform.isWindows
      ? WindowsServiceEngine()
      : WindowsXrayEngine();
  WindowsServiceEngine? get serviceEngine =>
      engine is WindowsServiceEngine ? engine as WindowsServiceEngine : null;
  bool get _serviceAttention => serviceEngine?.needsAttention ?? false;
  bool get _serviceMissing => serviceEngine?.serviceMissing ?? false;
  // Local data operations remain available when the new service is absent.
  // UNKNOWN, a stopped service, and an active or unverified session still lock edits.
  bool get _localEditsBlocked => connecting || engine.running ||
      (_serviceAttention && !(serviceEngine?.offlineEditingAvailable ?? false));
  bool get _localEditsAllowedNow => !_localEditsBlocked &&
      (!_serviceAttention || (serviceEngine?.canEditOffline ?? false));
  String get _idleServiceLabel => _serviceMissing
      ? 'Служба не установлена'
      : (serviceEngine?.uncertainWithoutSession ?? false)
      ? 'Служба недоступна'
      : 'Проверьте туннель';
  String get _rulesLockedMessage => _serviceAttention && !_needsDisconnect
      ? 'Состояние службы не подтверждено. Проверьте диагностику.'
      : 'Отключите VPN для изменения правил.';
  bool get _needsDisconnect =>
      engine.running || (serviceEngine?.needsDisconnect ?? false);
  late final AppLifecycleListener lifecycle;
  bool connecting = false;
  bool _disconnectingUi = false;
  String get _connectionActionLabel => _disconnectingUi
      ? 'Отключение…'
      : (serviceEngine?.waitingForReady ?? false)
      ? 'Ожидание сети…'
      : 'Подключение…';
  String connectionMessage = '';
  String? xrayVersion;
  Timer? _metricsTimer;
  Stopwatch? _sessionClock;
  TrafficSession _traffic = TrafficSession();
  bool _readingTraffic = false;
  bool _trafficAvailable = false;
  bool _measuring = false;
  int? _endpointLatency;
  int _ticks = 0;
  int _sessionGeneration = 0;
  bool _checkingTun = false;
  String _tunReport = '';
  DateTime? _tunCheckedAt;
  int _diagnosticGeneration = 0;

  Future<void> _checkTun() async {
    if (_checkingTun || connecting) return;
    final generation = _diagnosticGeneration;
    setState(() => _checkingTun = true);
    try {
      final report = await engine.checkNetwork();
      if (mounted && generation == _diagnosticGeneration) {
        setState(() {
          _tunReport = report;
          _tunCheckedAt = DateTime.now();
        });
      }
    } catch (_) {
      if (mounted && generation == _diagnosticGeneration) {
        setState(() {
          _tunReport = 'Не удалось прочитать состояние Windows.';
          _tunCheckedAt = DateTime.now();
        });
      }
    } finally {
      if (mounted) setState(() => _checkingTun = false);
    }
  }

  void _startMetrics() {
    _stopMetrics();
    _sessionClock = Stopwatch()..start();
    _traffic = TrafficSession();
    _ticks = 0;
    unawaited(_sampleTraffic());
    _metricsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !engine.running) return;
      setState(() {});
      if (++_ticks % 5 == 0) unawaited(_sampleTraffic());
    });
  }

  void _stopMetrics() {
    _sessionGeneration++;
    _metricsTimer?.cancel();
    _metricsTimer = null;
    _sessionClock?.stop();
    _sessionClock = null;
    _trafficAvailable = false;
    _traffic = TrafficSession();
  }

  Future<void> _sampleTraffic() async {
    final clock = _sessionClock;
    if (clock == null || _readingTraffic || !engine.running) return;
    final generation = _sessionGeneration;
    _readingTraffic = true;
    try {
      final service = serviceEngine;
      final sample = service == null
          ? await TunMetrics.read()
          : await service.readTraffic();
      if (!mounted || generation != _sessionGeneration || !engine.running) {
        return;
      }
      setState(() {
        _trafficAvailable = sample != null;
        if (sample != null) _traffic.add(sample, clock.elapsed);
      });
    } finally {
      _readingTraffic = false;
    }
  }

  Future<void> _measureLatency() async {
    final profile = snapshot.selected;
    if (profile == null || _measuring || connectionBusy || busy) return;
    setState(() {
      _measuring = true;
      _endpointLatency = null;
    });
    try {
      final ms = await TunMetrics.measureEndpoint(profile.host, profile.port);
      if (mounted && snapshot.selectedLink == profile.link) {
        setState(() => _endpointLatency = ms);
      }
    } catch (_) {
      if (mounted && snapshot.selectedLink == profile.link) {
        notify('Не удалось измерить время TCP-соединения с сервером.', kind: MoonRoadToastKind.error);
      }
    } finally {
      if (mounted) setState(() => _measuring = false);
    }
  }

  String get _elapsed =>
      _sessionClock == null ? '—' : formatDuration(_sessionClock!.elapsed);
  String get _latencyLabel => _measuring
      ? '…'
      : _endpointLatency == null
      ? '—'
      : '$_endpointLatency мс';
  String get _receivedLabel => _trafficAvailable && _traffic.hasRate
      ? formatBytes(_traffic.received)
      : '—';
  String get _sentLabel =>
      _trafficAvailable && _traffic.hasRate ? formatBytes(_traffic.sent) : '—';
  String get coreLabel => serviceEngine != null
      ? 'Xray • TUN'
      : !engine.available
      ? 'Xray не включён в сборку'
      : 'Xray ${xrayVersion ?? '—'} • TUN';
  bool get connectionBusy => connecting || engine.running || _serviceAttention;

  @override
  void dispose() {
    _toast.dispose();
    _updateCheckTimer?.cancel();
    _download?.cancel();
    _stopMetrics();
    _stopTrayPanelUpdates();
    if (Platform.isWindows) {
      _trayPanelChannel.setMethodCallHandler(null);
      _updateNoticeChannel.setMethodCallHandler(null);
    }
    if (Platform.isWindows) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    lifecycle.dispose();
    engine.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final service = serviceEngine;
    if (service != null) {
      connectionMessage = service.attentionMessage;
      service.onStateChanged = () {
        if (!mounted) return;
        if (connecting) {
          setState(() {});
          return;
        }
        setState(() {
          final wasRunning = _sessionClock != null;
          if (!service.running) _stopMetrics();
          _invalidateDiagnostic();
          connectionMessage = service.needsAttention
              ? service.attentionMessage
              : wasRunning && !service.running
              ? 'Сетевое ядро завершило работу.'
              : '';
        });
      };
      service.startMonitoring();
    }
    engine.onUnexpectedExit = () {
      if (!mounted) return;
      setState(() {
        _stopMetrics();
        _invalidateDiagnostic();
        connectionMessage = 'Сетевое ядро завершило работу.';
      });
    };
    lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        // A cancellable close request is not a real exit while the tray is ready.
        // Do not stop Xray here: the explicit tray exit owns VPN shutdown.
        if (Platform.isWindows && _trayReady) {
          if (!_exiting) {
            unawaited(_hideToTray());
          }
          return AppExitResponse.cancel;
        }
        // Preserve normal graceful exit when the tray is unavailable.
        if (connecting || busy || _refreshingSubscriptions || _downloadingUpdate || _installingUpdate) return AppExitResponse.cancel;
        try {
          if (!(serviceEngine?.canEditOffline ?? false)) await engine.disconnect();
          return AppExitResponse.exit;
        } catch (_) {
          return engine.running || _serviceAttention
              ? AppExitResponse.cancel
              : AppExitResponse.exit;
        }
      },
    );
    final loading = load();
    loadCoreVersion();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      WindowsProcessGuard.setCaptionTheme(!_light);
      unawaited(_finishStartup(loading));
    });
  }

  Future<void> loadCoreVersion() async {
    if (serviceEngine != null || !engine.available) return;
    try {
      final executable = WindowsXrayEngine.executable;
      final result = await Process.run(
        executable.path,
        ['version'],
        workingDirectory: executable.parent.path,
        runInShell: false,
      ).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0 || !mounted) return;
      final match = RegExp(r'Xray\s+(\d+\.\d+\.\d+)')
          .firstMatch(result.stdout.toString());
      if (match != null) setState(() => xrayVersion = match.group(1));
    } catch (_) {
      // Version is optional; no network request or connection change.
    }
  }

  Future<void> load() async {
    if (_refreshingSubscriptions) return;
    if (mounted) setState(() => busy = true);
    try {
      final loaded = await store.load();
      final loadedSplit = await splitStore.load();
      if (!mounted) return;
      setState(() {
        snapshot = loaded;
        splitRules = loadedSplit;
        storageReady = true;
      });
    } catch (_) {
      if (mounted) setState(() => storageReady = false);
      notify(
        'Не удалось открыть защищённое хранилище. Данные не перезаписаны.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void notify(String message, {MoonRoadToastKind kind = MoonRoadToastKind.info}) {
    if (!mounted) return;
    _toast.show(tr(message), kind: kind);
  }

  Future<void> change(Future<ProfileSnapshot?> Function() action,
      {String success = 'Изменения сохранены.'}) async {
    if (busy || _refreshingSubscriptions || !storageReady || !_localEditsAllowedNow || _exiting || _installingUpdate) return;
    setState(() => busy = true);
    try {
      final next = await action();
      if (next == null || !mounted) return;
      if (!_localEditsAllowedNow || _exiting || _installingUpdate) return;
      await store.save(next);
      if (!mounted) return;
      setState(() {
        if (snapshot.selectedLink != next.selectedLink) _endpointLatency = null;
        snapshot = next;
      });
      notify(success, kind: MoonRoadToastKind.success);
    } on FormatException catch (e) {
      notify(e.message, kind: MoonRoadToastKind.error);
    } catch (_) {
      notify('Не удалось сохранить данные. Попробуйте повторить.', kind: MoonRoadToastKind.error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  ProfileSnapshot merge(List<MoonRoadProfile> incoming) {
    final next = [...snapshot.profiles];
    final seen = next.map((p) => p.link).toSet();
    for (final p in incoming) {
      if (seen.add(p.link)) next.add(p);
    }
    if (next.length == snapshot.profiles.length) {
      throw const FormatException('Все эти профили уже добавлены.');
    }
    if (next.length > maxProfiles) {
      throw const FormatException('Максимум 100 профилей. Удалите ненужные.');
    }
    return ProfileSnapshot(next, snapshot.selectedLink ?? next.first.link);
  }

  Future<void> addKey(String input) =>
      change(() async => merge([MoonRoadProfile.parse(input)]));

  Future<void> addSubscription(String url) => change(() async {
    final source = validateSubscriptionUrl(url);
    if (subscriptionSources(snapshot).contains(source)) {
      return _prepareRefresh({source});
    }
    final result = await subscriptions.fetch(source);
    if (!mounted) return null;
    final next = importSubscription(snapshot, source, result, DateTime.now());
    return next;
  });

  Future<ProfileSnapshot?> _prepareRefresh(Set<String> sources) async {
    final next = await refreshSources(snapshot, sources, subscriptions.fetch);
    if (!mounted) return null;
    return next;
  }

  // Refresh immutable stored profiles, not the live Xray configuration.
  // Keep the connection controls independent from subscription network IO.
  Future<void> _refreshSubscriptions(Set<String> sources, String success) async {
    if (!_canRefreshSubscriptions || sources.isEmpty ||
        !subscriptionSources(snapshot).containsAll(sources)) return;
    final original = snapshot;
    setState(() => _refreshingSubscriptions = true);
    try {
      final next = await refreshAndSaveSources(original, sources, subscriptions.fetch,
        save: store.save,
        canCommit: () => mounted && !_exiting && !_installingUpdate && identical(snapshot, original));
      if (next == null || !mounted) return;
      setState(() {
        if (snapshot.selectedLink != next.selectedLink) _endpointLatency = null;
        snapshot = next;
      });
      notify(_pendingProfileChange ? 'Подписка обновлена. Изменения при следующем подключении.' : success,
        kind: MoonRoadToastKind.success);
    } on FormatException catch (e) {
      notify(e.message, kind: MoonRoadToastKind.error);
    } catch (_) {
      notify('Не удалось обновить подписку.', kind: MoonRoadToastKind.error);
    } finally {
      if (mounted) setState(() => _refreshingSubscriptions = false);
    }
  }

  Future<void> refreshProfile(MoonRoadProfile p) async {
    final source = p.subscriptionUrl;
    if (source == null) return;
    await _refreshSubscriptions({source}, 'Подписка обновлена.');
  }

  Future<void> refreshAllSubscriptions() => _refreshSubscriptions(
    subscriptionSources(snapshot), 'Подписки обновлены.');

  Future<void> select(MoonRoadProfile p) =>
      change(() async => ProfileSnapshot(snapshot.profiles, p.link));
  Future<void> delete(MoonRoadProfile p) => change(
    () async => ProfileSnapshot(
      snapshot.profiles.where((x) => x.link != p.link).toList(),
      snapshot.selectedLink,
    ),
  );

  Future<void> editSplit() async {
    if (busy || _refreshingSubscriptions || !_localEditsAllowedNow || !storageReady) return;
    setState(() => busy = true);
    try {
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => SplitPage(
            initial: splitRules,
            onSave: (next) async {
              if (!_localEditsAllowedNow) throw StateError('Service state changed');
              await splitStore.save(next);
              if (mounted) setState(() => splitRules = next);
            },
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void navigate(int index) => setState(() => page = index);

  static const _vpnConflictPrefix =
      'Обнаружен другой VPN или конфликтующий виртуальный адаптер: ';

  bool get _hasVpnConflict => connectionMessage.startsWith(_vpnConflictPrefix);

  Future<void> _showVpnConflict(String report) async {
    final adapter = report
        .substring(_vpnConflictPrefix.length)
        .split('. Отключите его и повторите подключение.')
        .first
        .trim();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.shield_outlined, color: Colors.amber, size: 36),
        title: Text(tr('Обнаружен другой VPN'), textAlign: TextAlign.center),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Отключите другое VPN-подключение и повторите попытку.')),
            if (adapter.isNotEmpty) ...[
              const SizedBox(height: 16),
              Card(
                color: _surface,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(Icons.alt_route, color: _accent),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              adapter,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              tr('Конфликтующее подключение'),
                              style: TextStyle(fontSize: 12, color: _muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('Понятно')),
          ),
        ],
      ),
    );
  }

  Future<void> connect({bool automatic = false, bool fromTray = false, bool? requestedDisconnect}) async {
    if ((!_startupReady && !automatic) ||
        _exiting ||
        _exitAfterConnection ||
        connecting ||
        busy ||
        !storageReady ||
        _measuring) {
      return;
    }
    final profile = snapshot.selected;
    final service = serviceEngine;
    if (service != null && _serviceAttention && !_needsDisconnect) {
      await service.refresh();
      if (mounted)
        setState(() {
          connectionMessage = service.needsAttention
              ? service.attentionMessage
              : '';
        });
      return;
    }
    if (requestedDisconnect != null && requestedDisconnect != _needsDisconnect) {
      return; // A stale native tray action must never reverse its intent.
    }
    if (!_needsDisconnect && profile == null) {
      navigate(1);
      return;
    }
    final disconnecting = _needsDisconnect;
    setState(() {
      if (!disconnecting) _sessionProfile = profile;
      _disconnectingUi = disconnecting;
      connecting = true;
      connectionMessage = '';
      _invalidateDiagnostic();
    });
    try {
      if (disconnecting) {
        await engine.disconnect();
        _sessionProfile = null;
        _stopMetrics();
      } else {
        await engine.connect(profile!, split: splitRules);
        if (mounted && engine.running) _startMetrics();
      }
    } on FormatException catch (e) {
      connectionMessage = e.message;
    } on CoreException catch (e) {
      connectionMessage = e.message;
    } catch (_) {
      connectionMessage = 'Ошибка сетевого ядра.';
    } finally {
      if (mounted) {
        setState(() {
          if (!engine.running) _stopMetrics();
          connecting = false;
          _disconnectingUi = false;
        });
      }
    }
    if (mounted && _exitAfterConnection) {
      _exitAfterConnection = false;
      await _exitFromTray();
      return;
    }
    if (automatic &&
        mounted &&
        (!engine.running || connectionMessage.isNotEmpty)) {
      await _restoreWindow();
      if (mounted && !_hasVpnConflict) {
        notify('Автоподключение не выполнено. Проверьте состояние VPN.');
      }
    }
    if (fromTray && mounted && connectionMessage.isNotEmpty) {
      await _restoreWindow();
    }
    if (mounted && _hasVpnConflict) {
      await _showVpnConflict(connectionMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 800;
        final extended = constraints.maxWidth >= 1000;
        final pages = [
          wide ? wideHome() : home(),
          ProfilesPage(
            profiles: snapshot.profiles,
            selected: snapshot.selected,
            busy: busy || _refreshingSubscriptions || !storageReady || _localEditsBlocked,
            refreshBusy: !_canRefreshSubscriptions,
            refreshing: _refreshingSubscriptions,
            onImport: addKey,
            onSubscription: addSubscription,
            onSelect: select,
            onDelete: delete,
            onRefresh: refreshProfile,
            onRefreshAll: refreshAllSubscriptions,
          ),
          diagnostics(),
          settings(),
        ];
        final content = Column(
          children: [
            MoonRoadToastHost(controller: _toast),
            if (!storageReady && !busy)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('Хранилище недоступно'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    TextButton(onPressed: load, child: Text(tr('Повторить'))),
                  ],
                ),
              ),
            Expanded(child: pages[page]),
          ],
        );
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: _scaled(kToolbarHeight),
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            surfaceTintColor: Colors.transparent,
            title: Image.asset(
              _light
                  ? 'assets/branding/wordmark_light.png'
                  : 'assets/branding/wordmark.png',
              width: _scaled(174),
              height: _scaled(36),
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              semanticLabel: 'MoonRoad',
              errorBuilder: (_, _, _) => const Text(
                'MoonRoad',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 25),
              ),
            ),
            actions: [
              Padding(
                padding: EdgeInsets.only(right: _scaled(18)),
                child: Center(
                  child: Text(
                    'v$version',
                    style: TextStyle(color: _subtle, fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: wide
                ? Row(
                    children: [
                      NavigationRail(
                        selectedIndex: page,
                        onDestinationSelected: navigate,
                        backgroundColor: _surface,
                        indicatorColor: _navIndicator,
                        extended: extended,
                        minExtendedWidth: _scaled(202),
                        selectedIconTheme: IconThemeData(
                          color: _accent,
                          size: _scaled(24),
                        ),
                        unselectedIconTheme: IconThemeData(
                          color: _muted,
                          size: _scaled(24),
                        ),
                        labelType: extended
                            ? NavigationRailLabelType.none
                            : NavigationRailLabelType.all,
                        destinations: [
                          NavigationRailDestination(
                            icon: const Icon(Icons.home_outlined),
                            selectedIcon: const Icon(Icons.home),
                            label: Text(tr('Главная')),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.layers_outlined),
                            selectedIcon: const Icon(Icons.layers),
                            label: Text(tr('Профили')),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.monitor_heart_outlined),
                            label: Text(tr('Диагностика')),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.settings_outlined),
                            selectedIcon: const Icon(Icons.settings),
                            label: Text(tr('Настройки')),
                          ),
                        ],
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: content),
                    ],
                  )
                : content,
          ),
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: page,
                  onDestinationSelected: navigate,
                  backgroundColor: _surface,
                  indicatorColor: _navIndicator,
                  height: 76,
                  destinations: [
                    NavigationDestination(
                      icon: const Icon(Icons.home_outlined),
                      selectedIcon: const Icon(Icons.home),
                      label: tr('Главная'),
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.layers_outlined),
                      selectedIcon: const Icon(Icons.layers),
                      label: tr('Профили'),
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.monitor_heart_outlined),
                      label: tr('Диагностика'),
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.settings_outlined),
                      selectedIcon: const Icon(Icons.settings),
                      label: tr('Настройки'),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget connectionPanel({bool wide = false}) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        tr('СОСТОЯНИЕ ПОДКЛЮЧЕНИЯ'),
        style: TextStyle(color: _muted, fontSize: 11, letterSpacing: 1.2),
      ),
      SizedBox(height: _scaled(wide ? 22 : 12)),
      Semantics(
        button: true,
        label: tr('Подключение'),
        child: Material(
          color: engine.running && !connecting && connectionMessage.isEmpty
              ? (_light ? const Color(0xFFDDF5E9) : const Color(0xFF193A33))
              : (_light ? const Color(0xFFE4EAFF) : const Color(0xFF222C46)),
          shape: CircleBorder(
            side: BorderSide(
              color:
                  (engine.running && !connecting && connectionMessage.isEmpty
                          ? _connected
                          : _accent)
                      .withValues(alpha: .6),
              width: _scaled(2),
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: connecting || busy || !_startupReady
                ? null
                : () => connect(),
            child: SizedBox(
              width: _scaled(wide ? 144 : 108),
              height: _scaled(wide ? 144 : 108),
              child: connecting
                  ? Center(
                      child: SizedBox(
                        width: _scaled(36),
                        height: _scaled(36),
                        child: CircularProgressIndicator(
                          strokeWidth: _scaled(3),
                        ),
                      ),
                    )
                  : Icon(
                      Icons.power_settings_new,
                      size: _scaled(wide ? 60 : 46),
                      color: engine.running && connectionMessage.isEmpty
                          ? _connected
                          : _accent,
                    ),
            ),
          ),
        ),
      ),
      SizedBox(height: _scaled(12)),
      Text(
        tr(
          connecting
              ? _connectionActionLabel
              : engine.running
              ? (connectionMessage.isEmpty ? 'Подключено' : 'Проверьте туннель')
              : _serviceAttention
              ? _idleServiceLabel
              : 'Не подключено',
        ),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
      ),
      SizedBox(height: _scaled(4)),
      Text(
        tr(
          _hasVpnConflict
              ? 'Отключите другой VPN'
              : connectionMessage.isNotEmpty
              ? connectionMessage
              : connecting
              ? (serviceEngine?.waitingForReady ?? false)
                  ? 'Windows завершает освобождение сетевого адаптера.'
                  : ''
              : engine.running
              ? (splitRules.enabled
                    ? 'Раздельное туннелирование · ${splitRules.ruleCount} правил'
                    : 'Подключение активно')
              : snapshot.selected == null
              ? 'Добавьте профиль подключения'
              : 'Нажмите для подключения',
        ),
        textAlign: TextAlign.center,
        style: TextStyle(color: _muted, fontSize: 13),
      ),
      if (connecting && (serviceEngine?.waitingForReady ?? false))
        TextButton(
          onPressed: () => serviceEngine?.cancelReadyWait(),
          child: Text(tr('Отмена')),
        ),
      if (wide || _sessionClock != null) ...[
        SizedBox(height: _scaled(5)),
        Text(
          tr('Время: $_elapsed'),
          style: TextStyle(color: _muted, fontSize: 12),
        ),
      ],
    ],
  );

  Widget profileTile() => Card(
    color: _surface,
    child: ListTile(
      minTileHeight: _scaled(72),
      contentPadding: EdgeInsets.symmetric(
        horizontal: _scaled(14),
        vertical: _uiScale == 1.0 ? 0 : _scaled(4),
      ),
      leading: Icon(Icons.public, color: _accent, size: _scaled(28)),
      title: Text(
        _displayedProfile == null
            ? tr('Выбрать профиль')
            : profileDisplayName(_displayedProfile!),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: snapshot.selected == null
          ? Text(
              tr('Нет выбранного профиля'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : _pendingProfileChange
          ? Text(tr('Изменения при следующем подключении'), maxLines: 2, overflow: TextOverflow.ellipsis)
          : engine.running && !connecting && connectionMessage.isEmpty
          ? Text(
              tr('Подключение активно'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : snapshot.selected!.lastUpdatedAt == null
          ? null
          : Text(profileUpdatedLabel(snapshot.selected!), maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: tr(snapshot.selected?.subscriptionUrl == null
                ? 'VLESS-ключи не обновляются. Для обновления используйте подписку.'
                : _refreshingSubscriptions ? 'Обновление подписки…' : 'Обновить профиль'),
            icon: _refreshingSubscriptions
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
            onPressed: !_canRefreshSubscriptions || snapshot.selected?.subscriptionUrl == null
                ? null : () => refreshProfile(snapshot.selected!),
          ),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () => navigate(1),
    ),
  );

  Widget metricsRow() => Row(
    children: [
      metric(
        Icons.speed,
        'TCP до сервера',
        value: _latencyLabel,
        onTap: snapshot.selected == null || _measuring || connectionBusy || busy
            ? null
            : _measureLatency,
        tooltip: 'Последний замер TCP до подключения VPN. Для нового замера отключите VPN.',
      ),
      metric(
        Icons.arrow_downward,
        'Получено',
        value: _receivedLabel,
        tooltip: 'Получено через виртуальный адаптер, включая прямой трафик',
      ),
      metric(
        Icons.arrow_upward,
        'Отправлено',
        value: _sentLabel,
        tooltip: 'Отправлено через виртуальный адаптер, включая прямой трафик',
      ),
    ],
  );

  Widget home() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            const SizedBox(height: 2),
            connectionPanel(),
            const SizedBox(height: 14),
            profileTile(),
            const SizedBox(height: 2),
            splitTile(),
            const SizedBox(height: 4),
            metricsRow(),
          ],
        ),
      ),
    ),
  );

  Widget wideHome() => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: _scaled(1200)),
      child: DesktopDashboard(
        horizontalPadding: _scaled(24),
        verticalPadding: _scaled(14),
        top: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Главная'),
              style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: _scaled(12)),
            LayoutBuilder(
              builder: (context, constraints) {
                final connection = Card(
                  color: _surface,
                  child: Padding(
                    padding: EdgeInsets.all(_scaled(16)),
                    child: connectionPanel(wide: true),
                  ),
                );
                final routing = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(
                        left: _scaled(8),
                        bottom: _scaled(4),
                      ),
                      child: Text(
                        tr('Сервер и маршрутизация'),
                        style: TextStyle(color: _muted),
                      ),
                    ),
                    profileTile(),
                    splitTile(),
                    _wideRoutingSummary(),
                  ],
                );
                if (constraints.maxWidth < _scaled(720)) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      connection,
                      SizedBox(height: _scaled(10)),
                      routing,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: connection),
                    SizedBox(width: _scaled(12)),
                    Expanded(child: routing),
                  ],
                );
              },
            ),
            SizedBox(height: _scaled(8)),
            metricsRow(),
            SizedBox(height: _scaled(8)),
          ],
        ),
        bottom: trafficChart(),
      ),
    ),
  );

  // These are saved rule counts, not live route or DNS health indicators.
  Widget _wideRoutingSummary() {
    final checkedAt = _tunCheckedAt;
    final canCheck = !_checkingTun && !connecting && !busy && !_exiting;
    Widget count(String label, int value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr(label), style: TextStyle(fontSize: 12, color: _muted)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              storageReady && !busy ? '$value' : '—',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return Card(
      color: _surface,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          _scaled(14),
          _scaled(10),
          _scaled(14),
          _scaled(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Сохранённые правила'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            SizedBox(height: _scaled(8)),
            Row(
              children: [
                count('IPv4', splitRules.ipv4Count),
                count('IPv6', splitRules.ipv6Count),
                count('Домены', splitRules.domains.length),
              ],
            ),
            SizedBox(height: _scaled(6)),
            Text(
              tr(
                _checkingTun
                    ? 'Проверяем…'
                    : checkedAt == null
                    ? 'Сеть ещё не проверена'
                    : 'Последняя проверка: ${TimeOfDay.fromDateTime(checkedAt).format(context)}',
              ),
              style: TextStyle(fontSize: 12, color: _muted),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: canCheck
                    ? () {
                        navigate(2);
                        unawaited(_checkTun());
                      }
                    : null,
                icon: Icon(Icons.fact_check_outlined, size: _scaled(18)),
                label: Text(tr('Проверить сеть Windows')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget metric(
    IconData icon,
    String label, {
    required String value,
    VoidCallback? onTap,
    required String tooltip,
  }) => Expanded(
    child: Tooltip(
      message: tr(tooltip),
      child: Card(
        color: _surface,
        child: InkWell(
          borderRadius: BorderRadius.circular(_scaled(12)),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: _scaled(7),
              horizontal: _scaled(4),
            ),
            child: Column(
              children: [
                Icon(icon, color: _accent, size: _scaled(20)),
                SizedBox(height: _scaled(6)),
                Text(tr(label), style: TextStyle(fontSize: 10, color: _muted)),
                SizedBox(height: _scaled(4)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(tr(value), style: const TextStyle(fontSize: 18)),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget trafficChart() {
    final history = _traffic.history;
    final last = history.isEmpty ? null : history.last;
    final show = _trafficAvailable && history.isNotEmpty;
    return Card(
      color: _surface,
      child: Padding(
        padding: EdgeInsets.all(_scaled(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Активность сети'),
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
            ),
            SizedBox(height: _scaled(5)),
            Text(
              tr('Трафик виртуального адаптера, включая прямые маршруты.'),
              style: TextStyle(color: _muted, fontSize: 12),
            ),
            SizedBox(height: _scaled(8)),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: show
                    ? CustomPaint(
                        painter: _TrafficPainter(
                          history,
                          _muted,
                          _connected,
                          _accent,
                        ),
                      )
                    : Center(
                        child: Text(
                          tr(
                            !engine.running
                                ? 'Подключитесь для отображения статистики'
                                : !_trafficAvailable
                                ? 'Ожидаем данные о трафике'
                                : 'Собираем первые измерения',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _muted),
                        ),
                      ),
              ),
            ),
            SizedBox(height: _scaled(8)),
            Wrap(
              spacing: _scaled(20),
              runSpacing: _scaled(8),
              children: [
                Text(
                  tr(
                    '↓ ${show && last != null ? "${formatBytes(last.received)}/с" : "—"}',
                  ),
                  style: TextStyle(color: _connected),
                ),
                Text(
                  tr(
                    '↑ ${show && last != null ? "${formatBytes(last.sent)}/с" : "—"}',
                  ),
                  style: TextStyle(color: _accent),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget splitTile() {
    final summary = !splitRules.enabled
        ? 'Выключено · полный туннель'
        : '${splitRules.mode == SplitMode.include ? "Только выбранные" : "Исключения"} · ${splitRules.ruleCount} правил';
    final canEdit = !_localEditsBlocked && !busy && !_refreshingSubscriptions && storageReady;
    return Card(
      color: _surface,
      child: ListTile(
        dense: _uiScale == 1.0,
        contentPadding: EdgeInsets.symmetric(
          horizontal: _scaled(14),
          vertical: _uiScale == 1.0 ? 0 : _scaled(4),
        ),
        leading: Icon(
          Icons.alt_route,
          color: splitRules.enabled ? _connected : _accent,
          size: _scaled(26),
        ),
        title: Text(
          tr('Раздельное туннелирование'),
          style: const TextStyle(fontSize: 14),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          tr(summary),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Icon(
          canEdit ? Icons.chevron_right : Icons.lock_outline,
          size: _scaled(20),
        ),
        onTap: canEdit
            ? editSplit
            : _localEditsBlocked
            ? () => notify(_rulesLockedMessage)
            : null,
      ),
    );
  }

  void _invalidateDiagnostic() {
    _diagnosticGeneration++;
    _tunReport = '';
    _tunCheckedAt = null;
  }

  String get _diagnosticMode => !splitRules.enabled
      ? 'Полный туннель'
      : '${splitRules.mode == SplitMode.include ? "Только выбранные" : "Исключения"} · IPv4: ${splitRules.ipv4Count}, IPv6: ${splitRules.ipv6Count}, домены: ${splitRules.domains.length}';

  String get _storageStatus => storageReady
      ? 'Доступно'
      : busy
      ? 'Проверяем…'
      : 'Недоступно';

  NetworkValidationReport? _validationReport;
  int _validationRetryCount = 0;
  bool _validationRunning = false;
  bool _validationStop = false;
  String _validationStatus = '';

  bool get _canValidate => _networkValidationMode && _canInstallUpdate &&
      !_validationRunning && !_downloadingUpdate && !_installingUpdate &&
      !_updateDialog && !engine.running && !_serviceAttention &&
      snapshot.selected != null && !splitRules.emptyInclude;

  Future<void> _validateNetwork() async {
    if (!_canValidate) return;
    final service = serviceEngine!;
    final profile = snapshot.selected!;
    final rules = splitRules;
    final report = NetworkValidationReport();
    final retryBaseline = service.identityRetries;
    setState(() {
      _validationReport = report;
      _validationRetryCount = 0;
      _validationRunning = true;
      _sessionProfile = profile;
      _validationStop = false;
      _validationStatus = 'Проверка выполняется';
      connecting = true;
      connectionMessage = '';
      _invalidateDiagnostic();
    });
    try {
      // Same production engine, profile, route policy and ownership checks.
      // No new connect after cancellation, failure or ambiguous state.
      for (var i = 0; i < 50 && !_validationStop && mounted; i++) {
        if (service.running || service.needsAttention) {
          throw StateError('Service not disconnected');
        }
        setState(() => _disconnectingUi = false);
        final before = service.lastConnectPerformance;
        await service.connect(profile, split: rules);
        final sample = service.lastConnectPerformance;
        if (!service.running || sample == null || identical(sample, before)) {
          throw StateError('Connect not confirmed');
        }
        report.connected(sample);
        _validationRetryCount = service.identityRetries - retryBaseline;
        if (mounted) setState(() => _disconnectingUi = true);
        final prior = service.lastDisconnectPerformance;
        // Finish the current cycle even if the user requested stop.
        await service.disconnect();
        final stop = service.lastDisconnectPerformance;
        if (service.running || service.needsAttention || stop == null || identical(stop, prior)) {
          throw StateError('Disconnect not confirmed');
        }
        report.disconnected(stop);
        if (mounted) setState(() {});
      }
      _validationStatus = report.cycles == 50 ? 'Проверка завершена' : 'Проверка остановлена';
    } catch (_) {
      _validationStatus = 'Проверка прервана. Проверьте состояние VPN.';
      connectionMessage = _validationStatus;
    } finally {
      _validationRetryCount = service.identityRetries - retryBaseline;
      _validationRunning = false;
      if (mounted) {
        setState(() {
          connecting = false;
          _disconnectingUi = false;
          if (service.running) {
            _startMetrics();
          } else {
            _stopMetrics();
          }
        });
      }
    }
  }

  Widget _performanceCard(WindowsServiceEngine service) {
    final connect = service.lastConnectPerformance;
    final disconnect = service.lastDisconnectPerformance;
    final phaseLabels = {
      'STATUS': 'Проверка службы', 'GUARD': 'Проверка сети',
      'READY': 'Готовность службы', 'PROFILE': 'Подготовка профиля и запуск туннеля',
      'CONFIRM': 'Подтверждение подключения',
    };
    String time(NetworkPerformance? sample) => sample == null
        ? '—' : '${(sample.totalMs / 1000).toStringAsFixed(3).replaceAll('.', appLanguage.value == 'ru' ? ',' : '.')} ${tr('с')}';
    return Card(
      color: _surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(title: Text(tr('Последнее успешное подключение')),
            trailing: Text(time(connect), style: const TextStyle(fontWeight: FontWeight.w600))),
          ListTile(title: Text(tr('Последнее успешное отключение')),
            trailing: Text(time(disconnect), style: const TextStyle(fontWeight: FontWeight.w600))),
          if (connect != null || disconnect != null)
            ExpansionTile(title: Text(tr('Подробности измерений')), children: [
              if (connect != null)
                for (final phase in connect.phases.entries)
                  ListTile(dense: true, title: Text(tr(phaseLabels[phase.key] ?? phase.key)),
                    trailing: Text('${phase.value} ${tr('мс')}')),
              for (final entry in service.performanceDiagnostics)
                ListTile(dense: true, title: Text(entry)),
            ]),
        ],
      ),
    );
  }

  Widget _validationCard() {
    final report = _validationReport;
    return Card(color: _surface, child: Padding(
      padding: EdgeInsets.all(_scaled(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Испытание NE 2.0'), style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(tr('50 циклов с выбранным профилем. VPN будет многократно отключаться. Закройте сетевые приложения и отключите другие VPN.')),
        if (report != null) ...[
          Text('${tr(_validationStatus)} · ${report.cycles}/50'),
          LinearProgressIndicator(value: report.cycles / 50),
          Text('P95 CONNECT: ${NetworkValidationReport.percentile95(report.connects)} ${tr('мс')}'),
          Text('P95 DISCONNECT: ${NetworkValidationReport.percentile95(report.disconnects)} ${tr('мс')}'),
          Text('${tr('Повторные попытки подключения')}: $_validationRetryCount'),
        ],
        if (_validationRunning)
          OutlinedButton(onPressed: _validationStop ? null : () => setState(() => _validationStop = true),
            child: Text(tr('Остановить после цикла')))
        else
          FilledButton(onPressed: _canValidate ? _validateNetwork : null,
            child: Text(tr('Начать 50 циклов'))),
      ]),
    ));
  }

  String get _diagnosticExport => [
    'MoonRoad v$version',
    'Ядро: $coreLabel',
    if (serviceEngine != null)
      'MoonRoad: ${serviceEngine!.serviceStatus}'
    else
      'Процесс Xray: ${engine.running ? "запущен" : "остановлен"}',
    'Защита процессов: ${WindowsProcessGuard.active ? "активна" : "не активна"}',
    'Настройки маршрутизации: $_diagnosticMode',
    'Хранилище профилей: $_storageStatus',
    if (_tunCheckedAt != null)
      'Локальная проверка: ${_tunCheckedAt!.toLocal().toIso8601String()}',
    if (_tunReport.isNotEmpty)
      _tunReport
    else
      'Сеть Windows не проверена в текущем состоянии.',
    if (serviceEngine != null) ...serviceEngine!.performanceDiagnostics,
    if (_validationReport != null) ...[
      _validationStatus,
      _validationReport!.journal,
      'IDENTITY_RETRIES=$_validationRetryCount',
    ],
    'Локальные события:',
    ...engine.diagnostics,
    'События Xray:',
    ...engine.xrayEvents.map((e) => e.details),
    'Доступность интернета не проверялась.',
  ].map(tr).join('\n');

  Future<void> _copyDiagnostics() async {
    try {
      await Clipboard.setData(ClipboardData(text: _diagnosticExport));
      notify('Диагностика скопирована.');
    } catch (_) {
      notify('Не удалось скопировать диагностику.', kind: MoonRoadToastKind.error);
    }
  }

  Widget diagnostics() {
    final visibleEvents = DiagnosticPresentation.events(
      engine.diagnostics, technical: _technicalDiagnosticsMode,
    );
    final visibleReport = DiagnosticPresentation.report(
      _tunReport, technical: _technicalDiagnosticsMode,
    );
    final hasEvents = visibleEvents.isNotEmpty || engine.xrayEvents.isNotEmpty;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _scaled(620)),
        child: ListView(
          padding: EdgeInsets.all(_scaled(20)),
          children: [
            Text(
              tr('Диагностика'),
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: _scaled(16)),
            Text(
              tr('Состояние системы'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            settingsTile(Icons.memory_outlined, 'Сетевое ядро', coreLabel),
            settingsTile(
              Icons.power_settings_new,
              'Состояние подключения',
              serviceEngine?.connectionStatusLabel ??
                  (connecting
                      ? _connectionActionLabel
                      : engine.running
                      ? 'Подключено'
                      : 'Не подключено'),
            ),

            settingsTile(
              Icons.alt_route,
              'Настройки маршрутизации',
              _diagnosticMode,
            ),
            SizedBox(height: _scaled(8)),
            FilledButton.icon(
              onPressed: _checkingTun || connecting ? null : _checkTun,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(
                tr(_checkingTun ? 'Проверяем…' : 'Проверить сеть Windows'),
              ),
            ),
            Card(
              color: _surface,
              child: Padding(
                padding: EdgeInsets.all(_scaled(12)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr(
                        _tunCheckedAt == null
                            ? 'Сеть ещё не проверена'
                            : 'Последняя проверка: ${TimeOfDay.fromDateTime(_tunCheckedAt!).format(context)}',
                      ),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (visibleReport.isNotEmpty) ...[
                      SizedBox(height: _scaled(6)),
                      Text(tr(visibleReport)),
                    ],
                  ],
                ),
              ),
            ),
            SizedBox(height: _scaled(12)),
            if (_technicalDiagnosticsMode && serviceEngine != null) ...[
              Text(tr('Производительность подключения'), style: const TextStyle(fontWeight: FontWeight.w600)),
              SizedBox(height: _scaled(6)),
              _performanceCard(serviceEngine!),
              SizedBox(height: _scaled(12)),
            ],
            if (_networkValidationMode && serviceEngine != null) ...[
              _validationCard(),
              SizedBox(height: _scaled(12)),
            ],
            Text(
              tr('Сетевые события'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            SizedBox(height: _scaled(6)),
            Card(
              color: _surface,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!hasEvents || _technicalDiagnosticsMode)
                    Padding(
                      padding: EdgeInsets.all(_scaled(12)),
                      child: Text(tr(hasEvents ? 'Есть сетевые события.' : 'Сетевые события не зарегистрированы.')),
                    ),
                  if (hasEvents || _technicalDiagnosticsMode) ExpansionTile(
                    title: Text(tr('Подробный журнал')),
                    subtitle: _technicalDiagnosticsMode ? Text(tr('Категории, время, повторения')) : null,
                    children: [
                      if (visibleEvents.isEmpty && engine.xrayEvents.isEmpty)
                        ListTile(title: Text(tr('Нет событий'))),
                      for (final event in engine.xrayEvents)
                        ListTile(
                          title: Text(tr(event.category)),
                          subtitle: Text(
                            tr(
                              '${event.level} · повторений: ${event.count}\nПервое: ${TimeOfDay.fromDateTime(event.firstSeen).format(context)} · последнее: ${TimeOfDay.fromDateTime(event.lastSeen).format(context)}',
                            ),
                          ),
                        ),
                      for (final event in visibleEvents)
                        ListTile(title: Text(tr(event))),
                    ],
                  ),
                ],
              ),
            ),
            if (connectionMessage.isNotEmpty) Text(tr(connectionMessage)),
            SizedBox(height: _scaled(8)),
            OutlinedButton.icon(
              onPressed: _copyDiagnostics,
              icon: const Icon(Icons.copy_outlined),
              label: Text(tr('Копировать диагностику')),
            ),
            if (_technicalDiagnosticsMode) ...[
              SizedBox(height: _scaled(12)),
              Text(tr('Проверка выполняется локально. Наличие маршрутов не подтверждает доступность интернета. Скопируйте диагностику, если нужна помощь с подключением.'),
                style: TextStyle(color: _muted, fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }

  Widget settings() => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: _scaled(520)),
      child: ListView(
        padding: EdgeInsets.all(_scaled(16)),
        children: [
          Text(
            tr('Настройки'),
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w600),
          ),
          SizedBox(height: _scaled(20)),
          Card(
            color: _surface,
            child: MoonRoadOptionTile(
              secondary: Icon(
                _light ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                color: _accent,
              ),
              title: Text(tr('Светлая тема')),
              subtitle: Text(
                tr(_light ? 'Светлое оформление' : 'Тёмное оформление'),
              ),
              value: _light,
              onChanged: _savingTheme ? null : _setTheme,
            ),
          ),
          Card(
            color: _surface,
            child: ListTile(
              leading: Icon(Icons.language, color: _accent),
              title: Text(tr('Язык интерфейса')),
              subtitle: Text(appLanguage.value == 'ru' ? 'Русский' : 'English'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _savingLanguage ? null : _showLanguageDialog,
            ),
          ),
          if (Platform.isWindows) ...[
            SizedBox(height: _scaled(14)),
            Padding(
              padding: EdgeInsets.fromLTRB(
                _scaled(12),
                0,
                _scaled(12),
                _scaled(6),
              ),
              child: Text(
                tr('Запуск приложения'),
                style: TextStyle(fontWeight: FontWeight.w600, color: _muted),
              ),
            ),
            Card(
              color: _surface,
              child: MoonRoadOptionTile(
                secondary: Icon(Icons.power_settings_new, color: _accent),
                title: Text(tr('Автоподключение')),
                subtitle: Text(
                  tr('Подключаться к выбранному профилю при запуске'),
                ),
                value: _autoConnect,
                onChanged:
                    !_startupReady || !_startupPrefsReady || _startupSaving
                    ? null
                    : (value) => _setStartupPreference(_autoConnectKey, value),
              ),
            ),
            Card(
              color: _surface,
              child: MoonRoadOptionTile(
                secondary: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: _accent,
                ),
                title: Text(tr('Запуск в трее')),
                subtitle: Text(tr('Сворачивать окно после запуска')),
                value: _startHidden,
                onChanged:
                    !_startupReady || !_startupPrefsReady || _startupSaving
                    ? null
                    : (value) => _setStartupPreference(_startHiddenKey, value),
              ),
            ),
            SizedBox(height: _scaled(10)),
          ],
          if (Platform.isWindows) _updateCard(),
          settingsTile(
            Icons.info_outline,
            'О приложении',
            'MoonRoad v$version',
            onTap: _showAbout,
          ),
        ],
      ),
    ),
  );

  Future<void> _showLanguageDialog() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(tr('Язык интерфейса')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in const {
              'ru': 'Русский',
              'en': 'English',
            }.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                selected: appLanguage.value == entry.key,
                leading: Icon(
                  appLanguage.value == entry.key
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: _accent,
                ),
                title: Text(entry.value),
                onTap: () => Navigator.of(dialogContext).pop(entry.key),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('Отмена')),
          ),
        ],
      ),
    );
    if (!mounted || selected == null) {
      return;
    }
    await _setLanguage(selected);
  }

  Future<void> _showAbout() async {
    final openLicenses = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset(
                'assets/branding/app_icon.png',
                width: 56,
                height: 56,
                semanticLabel: 'MoonRoad',
                errorBuilder: (_, _, _) =>
                    Icon(Icons.hub_outlined, color: _accent, size: 48),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'MoonRoad',
                    style: TextStyle(fontSize: 23, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr('Версия $version'),
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'MoonRoad — современный VPN-клиент, объединяющий гибкое управление сетевым трафиком, защищённое подключение и интуитивно понятный интерфейс.',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr('Доступен на платформах: Windows'),
              style: TextStyle(color: _muted),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Сторонние лицензии')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Закрыть')),
          ),
        ],
      ),
    );
    if (openLicenses == true && mounted) {
      await _openThirdPartyLicenses();
    }
  }

  Future<void> _openThirdPartyLicenses() async {
    if (!Platform.isWindows) {
      notify('Не удалось открыть файл лицензий.', kind: MoonRoadToastKind.error);
      return;
    }
    try {
      final bundle = File(Platform.resolvedExecutable).parent.path;
      final notices = File(
        '$bundle${Platform.pathSeparator}THIRD_PARTY_LICENSES.txt',
      );
      if (!await notices.exists()) {
        throw const FormatException('Missing notices');
      }
      final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
      await Process.start(
        '$windows\\System32\\notepad.exe',
        [notices.path],
        runInShell: false,
        mode: ProcessStartMode.detached,
      );
    } catch (_) {
      if (mounted) {
        notify('Не удалось открыть файл лицензий.', kind: MoonRoadToastKind.error);
      }
    }
  }

  Widget settingsTile(
    IconData icon,
    String title,
    String subtitle, {
    VoidCallback? onTap,
  }) => Card(
    color: _surface,
    child: ListTile(
      leading: Icon(icon, color: _accent),
      title: Text(tr(title)),
      subtitle: Text(tr(subtitle)),
      onTap: onTap,
      trailing: onTap == null ? null : const Icon(Icons.chevron_right),
    ),
  );
}

class _TrafficPainter extends CustomPainter {
  final List<TrafficRate> points;
  final Color gridColor, receiveColor, sendColor;
  _TrafficPainter(
    this.points,
    this.gridColor,
    this.receiveColor,
    this.sendColor,
  );

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final grid = Paint()
      ..color = gridColor.withValues(alpha: .18)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    var peak = 1.0;
    for (final p in points) {
      peak = math.max(peak, math.max(p.received, p.sent));
    }
    void plot(bool receive, Color color) {
      final path = Path();
      final paint = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      for (var i = 0; i < points.length; i++) {
        final x = points.length == 1
            ? size.width
            : size.width * i / (points.length - 1);
        final rate = receive ? points[i].received : points[i].sent;
        final y = size.height - (rate / peak) * size.height;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
        if (points.length == 1) {
          canvas.drawCircle(Offset(x, y), 2, Paint()..color = color);
        }
      }
      canvas.drawPath(path, paint);
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    plot(true, receiveColor);
    plot(false, sendColor);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TrafficPainter oldDelegate) => true;
}
