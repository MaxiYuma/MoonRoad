import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'engine.dart';

void main() => runApp(const SetupApp());

enum Stage { options, progress, done, failure, cancelled }

class SetupApp extends StatefulWidget {
  const SetupApp({super.key, this.runEngine, this.pickFolder = getDirectoryPath, this.serviceCheck = serviceCheckMode, this.closeGuard});
  final RunEngine? runEngine;
  final bool serviceCheck;
  final Future<void> Function(bool)? closeGuard;
  final Future<String?> Function({String? initialDirectory, String? confirmButtonText, bool? canCreateDirectories}) pickFolder;
  @override
  State<SetupApp> createState() => _SetupAppState();
}

class _SetupAppState extends State<SetupApp> {
  bool english = false;
  EngineProgress? progress;
  EngineResult? result;
  String? failure;
  bool picking = false, confirming = false;
  Stage stage = Stage.options;
  final folder = TextEditingController(text: Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path);
  String t(String ru, String en) => english ? en : ru;
  @override
  void dispose() { folder.dispose(); super.dispose(); }
  Future<void> browse() async {
    if (picking || stage == Stage.progress) return;
    setState(() => picking = true);
    try {
      final selected = await widget.pickFolder(initialDirectory: folder.text,
        confirmButtonText: t('Выбрать папку', 'Select folder'));
      if (mounted && selected != null) setState(() => folder.text = selected);
    } catch (e) {
      if (mounted) setState(() { failure = e.toString(); stage = Stage.failure; });
    } finally { if (mounted) setState(() => picking = false); }
  }
  Future<void> setCloseBlocked(bool blocked) async {
    if (widget.closeGuard != null) { await widget.closeGuard!(blocked); return; }
    await const MethodChannel('moonroad/setup_window').invokeMethod<void>('setCloseBlocked', blocked);
  }
  Future<void> start(BuildContext context) async {
    if (stage == Stage.progress || picking || confirming) return;
    if (widget.serviceCheck) {
      setState(() => confirming = true);
      final proceed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(t('Проверка службы', 'Service check')),
        content: Text(t('Будет выполнена временная замена службы с последующим откатом. После запуска прерывать проверку нельзя.', 'The service will be temporarily replaced and then restored. Once started, the check cannot be interrupted.')),
        actions: [TextButton(key: const Key('cancelBeforeStart'), onPressed: () => Navigator.pop(context, false), child: Text(t('Отмена', 'Cancel'))),
          FilledButton(key: const Key('confirmTrial'), onPressed: () => Navigator.pop(context, true), child: Text(t('Продолжить', 'Continue')))],
      ));
      if (!mounted) return;
      setState(() => confirming = false);
      if (proceed != true) return;
    }
    setState(() { stage = Stage.progress; progress = null; result = null; failure = null; });
    var locked = false;
    try {
      if (widget.serviceCheck) { await setCloseBlocked(true); locked = true; }
      final run = widget.runEngine ?? (widget.serviceCheck ? runServiceCheck : runIntegrationEngine);
      final r = await run(folder.text.trim(), english, (p) {
        if (mounted) setState(() => progress = p);
      });
      if (locked) { await setCloseBlocked(false); locked = false; }
      if (mounted) setState(() { result = r; stage = r.cancelled ? Stage.cancelled : r.ok ? Stage.done : Stage.failure; });
    } catch (e) {
      if (mounted) setState(() { failure = widget.serviceCheck ? t('Не удалось выполнить проверку. Проверьте состояние служб перед повторным запуском.', 'The check could not be completed. Verify the service state before retrying.') : e.toString(); stage = Stage.failure; });
    } finally {
      if (locked) {
        try { await setCloseBlocked(false); } catch (_) { /* Window remains locked; no forced exit. */ }
      }
    }
  }
  @override
  Widget build(BuildContext context) {
    const brightness = Brightness.dark;
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xff8799f4), brightness: brightness).copyWith(
      primary: const Color(0xffa9b8ff),
      onPrimary: const Color(0xff18213d),
      surface: const Color(0xff0c101b),
      onSurface: const Color(0xffe8edff),
    );
    return MaterialApp(debugShowCheckedModeBanner: false, title: 'MoonRoad', theme: ThemeData(
      useMaterial3: true, colorScheme: scheme, scaffoldBackgroundColor: scheme.surface,
      visualDensity: VisualDensity.compact,
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        minimumSize: const Size(0, 42), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      )),
    ), home: Builder(builder: (context) {
      final colors = Theme.of(context).colorScheme;
      final muted = const Color(0xff9ba8c1);
      return Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {
          final wide = constraints.maxWidth >= 630;
          final hero = SetupHeroPanel(subtitle: t('Твой путь в интернет', 'Your connection. Your journey.'), version: '0.9.10');
          final content = Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 6, 12, 4), child: Row(children: [
              Expanded(child: Text(widget.serviceCheck ? t('MR-06C5 · Проверка службы', 'MR-06C5 · Service check') : t('MR-06C4 · Проверка прогресса', 'MR-06C4 · Progress check'), style: TextStyle(color: muted, fontSize: 12))),
              TextButton(key: const Key('language'), onPressed: stage == Stage.progress ? null : () => setState(() => english = !english), child: Text(english ? 'EN' : 'RU')),
            ])),
            Divider(height: 1, color: colors.outlineVariant),
            Expanded(child: LayoutBuilder(builder: (context, inner) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
              child: ConstrainedBox(constraints: BoxConstraints(minHeight: (inner.maxHeight - 32).clamp(0.0, double.infinity).toDouble()), child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (stage == Stage.options) ...[
              Text(t('Установка MoonRoad', 'MoonRoad setup'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4), Text(widget.serviceCheck ? t('Обратимая проверка службы', 'Reversible service check') : t('Проверка этапов Inno Setup', 'Inno Setup stage check'), style: TextStyle(color: muted)), const SizedBox(height: 12),
              Text(widget.serviceCheck ? t('Временная замена службы и автоматический откат. Пользовательские данные не переносятся.', 'Temporary service replacement and automatic rollback. User data is not migrated.') : t('Проверка данных и установка тестового файла. VPN, службы и настройки не изменяются.', 'Data audit and test file installation. VPN, services and settings are not changed.'), style: TextStyle(color: muted, fontSize: 12)), const SizedBox(height: 12),
              if (!widget.serviceCheck) ...[
              TextField(controller: folder, decoration: InputDecoration(labelText: t('Папка для тестовой установки', 'Test installation folder'), isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)), prefixIcon: const Icon(Icons.folder_outlined, size: 19))),
              const SizedBox(height: 8), Align(alignment: Alignment.centerRight, child: OutlinedButton.icon(key: const Key('browse'), onPressed: picking ? null : browse, icon: const Icon(Icons.folder_open_outlined, size: 18), label: Text(t('Выбрать папку', 'Select folder')))),
              ],
              const SizedBox(height: 12), FilledButton(key: const Key('start'), onPressed: picking || confirming ? null : () => start(context), child: Text(widget.serviceCheck ? t('Проверить службу', 'Check service') : t('Установить тестовый компонент', 'Install test component'))),
            ] else if (stage == Stage.progress) ...[
              Text(t('Проверка установки', 'Checking installation'), style: Theme.of(context).textTheme.headlineSmall), const SizedBox(height: 12),
              LinearProgressIndicator(value: progress?.fraction, minHeight: 8, borderRadius: BorderRadius.circular(8)), const SizedBox(height: 8),
              Text(progress == null ? t('Ожидание данных движка…', 'Waiting for engine…') : progress!.fraction != null ? '${(progress!.fraction! * 100).floor()}%' : t('Выполняется…', 'In progress…'), style: TextStyle(color: muted)),
              const SizedBox(height: 8),
              for (final phase in widget.serviceCheck ? ServiceProgressProtocol.phases : EnginePhase.values.take(4))
                Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
                  Icon(progress != null && progress!.phase.index > phase.index ? Icons.check_circle_outline : progress?.phase == phase ? Icons.timelapse : Icons.radio_button_unchecked,
                    size: 17, color: progress != null && progress!.phase.index > phase.index ? const Color(0xff79d5bb) : progress?.phase == phase ? colors.primary : muted),
                  const SizedBox(width: 8), Expanded(child: Text(switch (phase) {
                    EnginePhase.preparing => t('Подготовка компонентов', 'Preparing components'),
                    EnginePhase.checkingData => t('Проверка пользовательских данных', 'Checking user data'),
                    EnginePhase.copying => t('Копирование тестового файла', 'Copying test file'),
                    EnginePhase.finalizing => t('Завершение проверки', 'Finalizing check'),
                    EnginePhase.serviceAudit => t('Проверка исходной службы', 'Checking existing service'),
                    EnginePhase.uac => t('Запрос прав администратора', 'Requesting administrator rights'),
                    EnginePhase.serviceWait => t('Ожидание временной службы', 'Waiting for temporary service'),
                    EnginePhase.ipc => t('Проверка IPC', 'Checking IPC'),
                    EnginePhase.rollback => t('Ожидание отката', 'Waiting for rollback'),
                  }, style: TextStyle(fontSize: 13, color: progress?.phase == phase ? colors.primary : muted))),
                ])),
              if (widget.serviceCheck) Text(t('Отмена недоступна до завершения проверки.', 'Cancellation is unavailable until the check finishes.'), style: TextStyle(color: muted, fontSize: 12)),
            ] else ...[
              Icon(stage == Stage.done ? Icons.check_circle_outline_rounded : stage == Stage.cancelled ? Icons.info_outline : Icons.error_outline_rounded, size: 48, color: stage == Stage.done ? const Color(0xff79d5bb) : stage == Stage.cancelled ? colors.primary : colors.error), const SizedBox(height: 12),
              Text(stage == Stage.done ? t('Проверка завершена', 'Check completed') : stage == Stage.cancelled ? t('Проверка отменена', 'Check cancelled') : t('Ошибка установки', 'Installation failed'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge), const SizedBox(height: 10),
              if (widget.serviceCheck && stage == Stage.cancelled) Text(t('Права администратора не предоставлены. Замена службы не начиналась.', 'Administrator rights were declined. Service replacement did not start.'), style: TextStyle(color: muted)),
              if (widget.serviceCheck && stage == Stage.done) Text(t('IPC проверен. Исходная служба восстановлена.', 'IPC checked. Original service restored.'), style: TextStyle(color: muted)),
              if (widget.serviceCheck && stage == Stage.failure && result != null) Text(t('Проверка не завершилась успешно. Перед повтором проверьте состояние служб.', 'The check did not succeed. Verify service state before retrying.'), style: TextStyle(color: colors.error)),
              if (result != null) ...[Text('${widget.serviceCheck ? t('Код проверки', 'Check exit code') : 'Inno Setup'}: ${result!.exitCode}', style: TextStyle(color: muted)), if (result!.logPath.isNotEmpty) SelectableText(result!.logPath, style: TextStyle(color: muted, fontSize: 11))],
              if (failure != null) SelectableText(failure!, style: TextStyle(color: colors.error, fontSize: 12)),
              const SizedBox(height: 12), FilledButton(onPressed: () => setState(() { stage = Stage.options; }), child: Text(t('Вернуться', 'Return'))),
            ],
              ])),
            ))),
          ]);
          return wide
              ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [SizedBox(width: constraints.maxWidth * .34, child: hero), Expanded(child: content)])
              : Column(children: [SizedBox(height: 90, width: double.infinity, child: hero), Expanded(child: content)]);
        })));
    }));
  }
}

class SetupHeroPanel extends StatelessWidget {
  const SetupHeroPanel({required this.subtitle, required this.version});
  final String subtitle, version;
  @override
  Widget build(BuildContext context) => ClipRect(child: Stack(fit: StackFit.expand, children: [
    const ColoredBox(color: Color(0xff10182d)),
    Image.asset('assets/moonroad_landscape.jpg', fit: BoxFit.cover, alignment: Alignment.center,
      errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xff10182d))),
    const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xB00B1020), Color(0x000B1020), Color(0x000B1020), Color(0x800B1020)],
      stops: [0, .30, .72, 1],
    ))),
    LayoutBuilder(builder: (context, c) => Padding(padding: EdgeInsets.all(c.maxHeight > 200 ? 20 : 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Image.asset('assets/moonroad_wordmark.png', width: c.maxHeight > 200 ? 210 : 160,
        height: c.maxHeight > 200 ? 42 : 30, alignment: Alignment.centerLeft,
        fit: BoxFit.contain, semanticLabel: 'MoonRoad',
        errorBuilder: (_, __, ___) => const Text('MoonRoad', style: TextStyle(
          color: Color(0xffe8edff), fontSize: 24, fontWeight: FontWeight.w700))),
      if (c.maxHeight > 200) ...[const Spacer(), Text(version, style: const TextStyle(color: Color(0xffdbe4ff), fontSize: 12))],
    ]))),
  ]));
}
