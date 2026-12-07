import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'install_contract.dart';
import 'local_install_backend.dart';
import 'install_destination.dart';
import 'main.dart' show SetupHeroPanel;

void main() => runApp(const InstallApp(
  backend: bool.fromEnvironment('MOONROAD_LOCAL_INTEGRATION') ? LocalInstallBackend() : null,
));

class InstallApp extends StatefulWidget {
  const InstallApp({super.key, this.backend, this.closeGuard, this.pickFolder = getDirectoryPath});
  final InstallBackend? backend;
  final Future<void> Function(bool)? closeGuard;
  final Future<String?> Function({String? initialDirectory, String? confirmButtonText, bool? canCreateDirectories}) pickFolder;
  @override
  State<InstallApp> createState() => _InstallAppState();
}

class _InstallAppState extends State<InstallApp> {
  final folder = TextEditingController(text: '${Platform.environment['ProgramFiles'] ?? r'C:\Program Files'}\\MoonRoad');
  bool english = Platform.environment['MOONROAD_SETUP_LANGUAGE'] == 'en';
  bool desktop = false, busy = false, picking = false;
  bool preparationFailed = false, launchFailed = false;
  bool savingReport = false;
  String? reportStatus;
  InstallPhase? phase;
  InstallKind? kind;
  bool readingMode = false, modeReadFailed = false;
  bool get fixedFolder => kind == InstallKind.update ||
      (widget.backend is LocalInstallBackend && const bool.fromEnvironment('MOONROAD_DIRECT_INSTALLER'));
  bool get canStart => widget.backend != null && !busy && !picking && !readingMode && !modeReadFailed;
  @override
  void initState() {
    super.initState();
    final backend = widget.backend;
    if (backend is InstallModeProbe) {
      readingMode = true;
      _readMode();
    }
  }
  InstallRequest currentRequest() => InstallRequest(folder: folder.text.trim(), desktopShortcut: desktop, english: english);
  Future<void> _readMode() async {
    final backend = widget.backend;
    if (backend is! InstallModeProbe) return;
    try {
      final plan = await (backend as InstallModeProbe).preview(currentRequest());
      if (mounted) setState(() { kind = plan.kind; folder.text = plan.destination; modeReadFailed = false; });
    } catch (_) {
      if (mounted) setState(() { modeReadFailed = true; });
    } finally { if (mounted) setState(() => readingMode = false); }
  }
  String get operationTitle => switch(kind) {
    InstallKind.migration => t('Переход на MoonRoad','Migrate to MoonRoad'),
    InstallKind.update => t('Переустановка MoonRoad','Reinstall MoonRoad'),
    _ => t('Установка MoonRoad','Install MoonRoad'),
  };
  String get operationButton => switch(kind) {
    InstallKind.migration => t('Обновить','Upgrade'),
    InstallKind.update => t('Переустановить','Reinstall'),
    _ => t('Установить','Install'),
  };
  String get successTitle => kind == InstallKind.update ? t('MoonRoad переустановлен','MoonRoad reinstalled') : t('MoonRoad установлен','MoonRoad is installed');
  InstallReceipt? receipt;
  String t(String ru, String en) => english ? en : ru;
  @override
  void dispose() { folder.dispose(); super.dispose(); }
  Future<void> lock(bool value) async {
    if (widget.closeGuard != null) { await widget.closeGuard!(value); return; }
    await const MethodChannel('moonroad/setup_window').invokeMethod<void>('setCloseBlocked', value);
  }
  String phaseName(InstallPhase p) => switch(p) {
    InstallPhase.preflight => t('Проверка системы', 'Checking system'),
    InstallPhase.backup => t('Резервное копирование', 'Backing up'),
    InstallPhase.payload => t('Размещение компонентов', 'Installing components'),
    InstallPhase.data => t('Перенос пользовательских данных', 'Migrating user data'),
    InstallPhase.service => t('Настройка системной службы', 'Configuring service'),
    InstallPhase.registration => t('Регистрация программы', 'Registering application'),
    InstallPhase.verify => t('Проверка установки', 'Verifying installation'),
    InstallPhase.commit => t('Завершение установки', 'Committing installation'),
    InstallPhase.rollback => t('Восстановление предыдущего состояния', 'Rolling back'),
  };
  Future<void> browse() async {
    if (busy || picking || readingMode || fixedFolder) return;
    setState(() => picking = true);
    try {
      final path = await widget.pickFolder(initialDirectory: pickerInitialDirectory(folder.text), confirmButtonText: t('Выбрать папку','Select folder'));
      if (mounted && path != null) {
        final destination = normalizeInstallDestination(path);
        setState(() { folder.text = destination; preparationFailed = false; });
      }
    } catch (_) {
      if (mounted) setState(() => preparationFailed = true);
    } finally { if (mounted) setState(() => picking = false); }
  }
  Future<void> saveDiagnostic(InstallReceipt r) async {
    if (savingReport || r.diagnostic.isEmpty) return;
    setState(() { savingReport = true; reportStatus = null; });
    try {
      final location = await getSaveLocation(suggestedName: 'MoonRoad-Diagnostic.txt');
      if (location == null) return;
      await File(location.path).writeAsString(r.diagnostic, flush: true);
      if (mounted) setState(() => reportStatus = t('Отчёт сохранён. Передайте его разработчику.','Report saved. Send it to the developer.'));
    } catch (_) {
      if (mounted) setState(() => reportStatus = t('Не удалось сохранить отчёт.','Unable to save the report.'));
    } finally { if (mounted) setState(() => savingReport = false); }
  }
  Future<void> start(BuildContext context) async {
    final backend = widget.backend;
    if (backend == null || !canStart) return;
    setState(() { busy = true; preparationFailed = false; receipt = null; phase = null; reportStatus = null; });
    var locked = false;
    var executing = false;
    try {
      if (!fixedFolder) folder.text = normalizeInstallDestination(folder.text.trim());
      final request = currentRequest();
      final plan = await backend.prepare(request);
      if (!mounted || !context.mounted) return;
      // If the detected installation changed, show the new mode before allowing a new click.
      if (kind != null && (kind != plan.kind || (plan.kind == InstallKind.update && folder.text != plan.destination))) {
        setState(() { kind = plan.kind; if (fixedFolder) folder.text = plan.destination; preparationFailed = true; });
        return;
      }
      setState(() { kind = plan.kind; folder.text = plan.destination; });
      final approved = plan.kind != InstallKind.migration || (await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(t('Переход на MoonRoad','Migrate to MoonRoad')),
        content: Text('${plan.destination}\n\n${t('Предыдущая версия будет заменена на MoonRoad. Ваши настройки, профили, подписки и правила раздельного туннелирования будут автоматически перенесены.','The previous version will be replaced by MoonRoad. Your settings, profiles, subscriptions and split tunneling rules will be transferred automatically.')}'),
        actions: [TextButton(key: const Key('installCancel'), onPressed: () => Navigator.pop(context,false), child: Text(t('Отмена','Cancel'))),
          FilledButton(key: const Key('installConfirm'), onPressed: () => Navigator.pop(context,true), child: Text(t('Продолжить','Continue')))],
      )) == true);
      if (!mounted || !approved) return;
      await lock(true); locked = true;
      if (!mounted) return;
      executing = true;
      setState(() => phase = InstallPhase.preflight);
      // Draw the progress screen before the native UAC call can block the UI thread.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final r = await backend.execute(plan, (p) { if (mounted) setState(() => phase = p); });
      if (mounted) setState(() => receipt = r);
    } catch (_) {
      if (mounted) setState(() {
        if (executing) { receipt = const InstallReceipt(outcome: InstallOutcome.recoveryRequired, exitCode: 1); }
        else { preparationFailed = true; }
      });
    } finally {
      if (locked) { try { await lock(false); } catch (_) { /* no forced exit */ } }
      if (mounted) setState(() => busy = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xff8799f4), brightness: Brightness.dark).copyWith(
      primary: const Color(0xffa9b8ff), onPrimary: const Color(0xff18213d), surface: const Color(0xff0c101b), onSurface: const Color(0xffe8edff));
    const muted = Color(0xff9ba8c1);
    final r = receipt;
    final aclBlocked = r != null && !r.ok && r.aclRejected && r.outcome != InstallOutcome.cancelledBeforeChanges;
    final recover = r != null && !r.ok && r.outcome != InstallOutcome.cancelledBeforeChanges && r.outcome != InstallOutcome.rolledBack;
    return MaterialApp(debugShowCheckedModeBanner: false, title: 'MoonRoad', theme: ThemeData(useMaterial3: true, colorScheme: scheme, scaffoldBackgroundColor: scheme.surface, visualDensity: VisualDensity.compact,
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(0,42), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))))),
      home: Builder(builder: (context) => Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context,c) {
        final hero = SetupHeroPanel(subtitle: t('Твой путь в интернет','Your connection. Your journey.'), version: '1.0.1');
        final content = Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(20,6,12,4), child: Row(children: [
            const Spacer(),
            TextButton(key: const Key('installLanguage'), onPressed: busy || picking ? null : () => setState(() => english = !english), child: Text(english ? 'EN':'RU')),
          ])),
          Expanded(child: LayoutBuilder(builder: (context,inner) => SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24,16,24,16), child: ConstrainedBox(constraints: BoxConstraints(minHeight: (inner.maxHeight-32).clamp(0.0,double.infinity).toDouble()), child: Column(mainAxisAlignment: MainAxisAlignment.center,crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (busy && phase != null) ...[
              Text(operationTitle,style: Theme.of(context).textTheme.titleLarge), const SizedBox(height: 16),
              const LinearProgressIndicator(), const SizedBox(height: 12), Text(phase == InstallPhase.preflight ? t('Проверка системы...','Checking system...') : phaseName(phase!)), const SizedBox(height: 12),
              Text(t('Не закрывайте установщик до завершения операции.','Keep the installer open until the operation finishes.'),style: const TextStyle(color: muted)),
            ] else if (r != null && !busy) ...[
              Icon(r.ok ? Icons.check_circle_outline_rounded : !aclBlocked && r.outcome == InstallOutcome.cancelledBeforeChanges ? Icons.info_outline : Icons.error_outline_rounded, size: 48, color: r.ok ? const Color(0xff79d5bb) : !aclBlocked && r.outcome == InstallOutcome.cancelledBeforeChanges ? scheme.primary : scheme.error), const SizedBox(height: 12),
              Text(r.ok ? successTitle : aclBlocked ? t('Небезопасные разрешения Windows','Unsafe Windows permissions') : r.outcome == InstallOutcome.cancelledBeforeChanges ? t('Установка отменена','Installation cancelled') : t('Установка не завершена','Installation did not complete'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8), Text(r.ok ? t('Приложение готово к использованию.','The application is ready to use.') : r.outcome == InstallOutcome.cancelledBeforeChanges ? t('Изменения не внесены.','No changes were made.') : recover ? t('Не удалось подтвердить итог установки. Не повторяйте установку до проверки журнала.','The final installation state could not be confirmed. Do not retry until the log has been reviewed.') : t('Предыдущее состояние восстановлено.','Previous state restored.'),style: const TextStyle(color: muted)),
              if (aclBlocked) ...[
                const SizedBox(height: 8),
                Text(t('Повышенный установщик отклонил системный путь до развёртывания компонентов. MoonRoad не может гарантировать безопасность службы. Передайте отчёт разработчику.','The elevated installer rejected the system path before staging. MoonRoad cannot guarantee service security. Send the report to the developer.'), key: const Key('unsafeWindowsPermissions'), style: TextStyle(color: scheme.error)),
              ],
              if (!r.ok) ...[const SizedBox(height: 8),Text('${t('Код завершения','Exit code')}: ${r.exitCode}',style: const TextStyle(color: muted))],
              if (r.logPath.isNotEmpty) ...[const SizedBox(height: 8),SelectableText('${t('Журналы Inno Setup (папка)','Inno Setup logs (directory)')}: ${r.logPath}',style: const TextStyle(fontSize:11,color: muted))],
              if (!r.ok && r.diagnostic.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(t('Сохраните отчёт об установке и передайте его разработчику. Проверьте содержимое отчёта перед отправкой.','Save the installation report and send it to the developer. Review its contents before sharing.'),style: const TextStyle(color: muted)),
                const SizedBox(height: 8),
                OutlinedButton(key: const Key('saveInstallDiagnostic'), onPressed: savingReport ? null : () => saveDiagnostic(r), child: Text(t('Сохранить отчёт','Save report'))),
                if (reportStatus != null) Text(reportStatus!,style: const TextStyle(color: muted)),
              ],
              if (r.ok) ...[const SizedBox(height:12),FilledButton(onPressed: () async { try { await const MethodChannel('moonroad/setup_window').invokeMethod<void>('launchInstalledClient'); } catch (_) { if (mounted) setState(() => launchFailed = true); } },child: Text(t('Запустить MoonRoad','Launch MoonRoad')))],
              if (launchFailed) Text(t('Не удалось запустить MoonRoad','Unable to launch MoonRoad'),style: TextStyle(color:scheme.error)),
              if (!r.ok && !recover) ...[const SizedBox(height:12),FilledButton(onPressed: () => setState(() { receipt = null; phase = null; }),child: Text(t('Вернуться','Return')))],
            ] else ...[
              Text(operationTitle,style: Theme.of(context).textTheme.titleLarge), const SizedBox(height: 12),
              TextField(key: const Key('installFolder'), controller: folder, enabled: !busy && !picking && !readingMode && !fixedFolder, decoration: InputDecoration(labelText: t('Папка установки','Installation folder'),border: const OutlineInputBorder())),
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerRight,child: OutlinedButton.icon(key: const Key('installBrowse'), onPressed: busy || picking || readingMode || fixedFolder ? null : browse,icon: const Icon(Icons.folder_open_outlined,size:18),label: Text(t('Выбрать папку','Select folder')))),
              const SizedBox(height: 10),
              CheckboxListTile(key: const Key('desktopShortcut'), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), contentPadding: const EdgeInsets.symmetric(horizontal: 8), value: desktop, onChanged: busy || picking ? null : (v) => setState(() => desktop = v ?? false), title: Text(t('Создать ярлык на рабочем столе','Create a desktop shortcut'),style: const TextStyle(fontSize:13))),
              const SizedBox(height: 6),
              if (widget.backend == null) Text(t('Механизм постоянной установки ещё не подключён.','The permanent installation engine is not available yet.'),style: const TextStyle(color: muted,fontSize:12)),
              if (readingMode) Text(t('Определение режима установки...','Detecting installation...'),style: const TextStyle(color: muted,fontSize:12)),
              if (modeReadFailed) ...[Text(t('Не удалось определить установленную версию.','Unable to detect installed version.'),style: TextStyle(color:scheme.error,fontSize:12)),TextButton(onPressed: () { setState(() { readingMode = true; }); _readMode(); },child: Text(t('Повторить','Retry')))],
              if (preparationFailed) Text(t('Не удалось подготовить установку.','Unable to prepare installation.'),style: TextStyle(color:scheme.error,fontSize:12)),
              const SizedBox(height:12), FilledButton(key: const Key('installStart'),onPressed: canStart ? () => start(context) : null,child: Text(operationButton)),
            ],
          ]))))),
        ]);
        return c.maxWidth >= 630 ? Row(crossAxisAlignment: CrossAxisAlignment.stretch,children: [SizedBox(width:c.maxWidth*.34,child:hero),Expanded(child:content)]) : Column(children:[SizedBox(height:90,width:double.infinity,child:hero),Expanded(child:content)]);
      })))));
  }
}
