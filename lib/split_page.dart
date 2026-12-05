import 'l10n/strings.dart';

import 'package:material_ui/material_ui.dart';
import 'package:file_selector/file_selector.dart';

import 'models/split_rules.dart';
import 'services/iplist_service.dart';
import 'ui/option_tile.dart';
import 'ui/moonroad_toast.dart';

class SplitPage extends StatefulWidget {
  final SplitRules initial;
  final Future<void> Function(SplitRules) onSave;
  const SplitPage({super.key, required this.initial, required this.onSave});
  @override
  State<SplitPage> createState() => _SplitPageState();
}

class _SplitPageState extends State<SplitPage> {
  late bool enabled = widget.initial.enabled;
  late SplitMode mode = widget.initial.mode;
  late List<String> addresses = [...widget.initial.addresses];
  late List<String> domains = [...widget.initial.domains];
  bool busy = false;
  final _toast = MoonRoadToast();
  void _notice(String message, {bool error = false}) {
    if (!mounted) return;
    _toast.show(tr(message),
      kind: error ? MoonRoadToastKind.error : MoonRoadToastKind.success);
  }

  @override
  void dispose() {
    _toast.dispose();
    super.dispose();
  }
  final service = IpListService();

  // Persist first; only reflect settings that were actually saved.
  Future<void> commit({
    bool? nextEnabled,
    SplitMode? nextMode,
    List<String>? nextAddresses,
    List<String>? nextDomains,
    required String success,
  }) async {
    final wasBusy = busy;
    setState(() => busy = true);
    try {
      final next = SplitRules(
        enabled: nextEnabled ?? enabled,
        mode: nextMode ?? mode,
        addresses: nextAddresses ?? addresses,
        domains: nextDomains ?? domains,
      );
      await widget.onSave(next);
      if (!mounted) return;
      setState(() {
        enabled = next.enabled;
        mode = next.mode;
        addresses = [...next.addresses];
        domains = [...next.domains];
      });
      _notice(success);
    } on FormatException catch (e) {
      _notice(e.message, error: true);
    } catch (_) {
      _notice('Не удалось сохранить изменения. Повторите действие.', error: true);
    } finally {
      if (mounted) setState(() => busy = wasBusy);
    }
  }

  Future<String?> ask(
    String title,
    String hint, {
    bool multiline = false,
    String initial = '',
  }) async {
    final controller = TextEditingController(text: initial);
    try {
      return await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(tr(title)),
          content: TextField(
            controller: controller,
            maxLines: multiline ? 8 : 1,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: hint),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(tr('Отмена')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, controller.text),
              child: Text(tr('Применить')),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> edit() async {
    final text = await ask(
      'IP-адреса и подсети',
      '192.0.2.0/24',
      multiline: true,
      initial: addresses.join('\n'),
    );
    if (text == null || !mounted) return;
    try {
      final next = parseAddresses(text);
      await commit(
        nextAddresses: next,
        success: 'Сохранено правил: ${next.length}.',
      );
    } on FormatException catch (e) {
      _notice(e.message, error: true);
    }
  }

  Future<void> editDomains() async {
    final text = await ask(
      'Домены и сайты',
      'example.org',
      multiline: true,
      initial: domains.join('\n'),
    );
    if (text == null || !mounted) return;
    try {
      final next = parseDomains(text);
      await commit(
        nextDomains: next,
        success: 'Сохранено доменов: ${next.length}.',
      );
    } on FormatException catch (e) {
      _notice(e.message, error: true);
    }
  }

  Future<void> clearAll({bool clearDomains = false}) async {
    final count = clearDomains ? domains.length : addresses.length;
    if (busy || count == 0) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr(clearDomains
            ? 'Удалить все домены?'
            : 'Удалить все IP-адреса и подсети?')),
        content: Text(
          tr(
            'Будет удалено правил: $count.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(tr('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(tr('Удалить все')),
          ),
        ],
      ),
    );
    if (approved != true || !mounted || busy) return;
    if (clearDomains) {
      await commit(nextDomains: [], success: 'Список очищен.');
    } else {
      await commit(nextAddresses: [], success: 'Список очищен.');
    }
  }

  Future<void> importList() async {
    if (busy) return;
    _toast.dismiss();
    setState(() => busy = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: tr('Списки IP/CIDR'),
            extensions: ['txt', 'cidr', 'json', 'list', 'iplist'],
            mimeTypes: [
              'text/plain',
              'application/json',
              'application/octet-stream',
            ],
            uniformTypeIdentifiers: [
              'public.plain-text',
              'public.json',
              'public.data',
            ],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final incoming = await service.fromSelectedFile(file);
      if (!mounted) return;
      if (addresses.isEmpty) {
        final next = applyImportedAddresses(
          addresses,
          incoming,
          IpImportMode.append,
        );
        await commit(
          nextAddresses: next,
          success: 'Добавлено и сохранено: ${next.length}.',
        );
        return;
      }
      final mergedCount = {...addresses, ...incoming}.length;
      final choice = await showDialog<IpImportMode>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(tr('Импорт адресов')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr(
                    'В файле: ${incoming.length}\nВ текущем списке: ${addresses.length}',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => Navigator.pop(d, IpImportMode.replace),
                  child: Text(
                    tr('Заменить существующий список'),
                    textAlign: TextAlign.center,
                  ),
                ),
                Text(
                  tr(
                    'Старые правила будут удалены. Всего: ${incoming.length}.',
                  ),
                  style: const TextStyle(fontSize: 12, color: Colors.white60),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: mergedCount > maxSplitRules
                      ? null
                      : () => Navigator.pop(d, IpImportMode.append),
                  child: Text(
                    tr('Добавить к существующим'),
                    textAlign: TextAlign.center,
                  ),
                ),
                Text(
                  tr(
                    mergedCount > maxSplitRules
                        ? 'Превышен лимит 10 000 правил.'
                        : 'Новых: ${mergedCount - addresses.length}. Всего: $mergedCount.',
                  ),
                  style: const TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(tr('Отмена')),
            ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      final next = applyImportedAddresses(addresses, incoming, choice);
      final added = next.length - addresses.length;
      await commit(
        nextAddresses: next,
        success: choice == IpImportMode.replace
            ? 'Список заменён и сохранён. Всего: ${next.length}.'
            : 'Добавлено и сохранено: $added. Всего: ${next.length}.',
      );
    } on FormatException catch (e) {
      _notice(e.message, error: true);
    } catch (_) {
      _notice('Не удалось прочитать список. Проверьте файл.', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _routingNote(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Align(alignment: Alignment.centerLeft,
      child: Text(tr(text), style: Theme.of(context).textTheme.bodySmall)),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          tr('Раздельное туннелирование'),
          style: const TextStyle(fontSize: 18),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            MoonRoadToastHost(controller: _toast),
            Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    MoonRoadOptionTile(
                      title: Text(tr('Раздельное туннелирование')),
                      value: enabled,
                      onChanged: busy
                          ? null
                          : (v) => commit(
                              nextEnabled: v,
                              success: v
                                  ? 'Раздельное туннелирование включено.'
                                  : 'Раздельное туннелирование выключено.',
                            ),
                    ),
                    const SizedBox(height: 12),
                    Text(tr('Режим работы')),
                    ListTile(
                      leading: Icon(
                        mode == SplitMode.include
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                      ),
                      title: Text(tr('Только выбранные адреса через VPN')),
                      onTap: busy || !enabled
                          ? null
                          : () => commit(
                              nextMode: SplitMode.include,
                              success: 'Режим сохранён.',
                            ),
                    ),
                    ListTile(
                      leading: Icon(
                        mode == SplitMode.exclude
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                      ),
                      title: Text(tr('Исключить выбранные адреса из VPN')),
                      onTap: busy || !enabled
                          ? null
                          : () => commit(
                              nextMode: SplitMode.exclude,
                              success: 'Режим сохранён.',
                            ),
                    ),
                    Text(
                      tr(
                        !enabled
                            ? 'Полный туннель'
                            : mode == SplitMode.include
                            ? 'Остальной трафик напрямую.'
                            : 'Выбранные адреса напрямую.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const Divider(height: 28),
                    ListTile(
                      leading: const Icon(Icons.list),
                      title: Text(tr('IP-адреса и подсети')),
                      subtitle: Text(
                        'IPv4: ${addresses.where((a) => !a.contains(':')).length} · IPv6: ${addresses.where((a) => a.contains(':')).length}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy ? null : edit,
                    ),
                    ListTile(
                      leading: const Icon(Icons.public),
                      title: Text(tr('Домены и сайты')),
                      subtitle: Text(
                        tr('${domains.length} правил'),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy ? null : editDomains,
                    ),
                    ListTile(
                      leading: const Icon(Icons.delete_sweep_outlined),
                      title: Text(tr('Удалить все IP-адреса')),
                      enabled: !busy && addresses.isNotEmpty,
                      onTap: busy || addresses.isEmpty ? null : () => clearAll(),
                    ),
                    ListTile(
                      leading: const Icon(Icons.delete_sweep_outlined),
                      title: Text(tr('Удалить все домены')),
                      enabled: !busy && domains.isNotEmpty,
                      onTap: busy || domains.isEmpty
                          ? null
                          : () => clearAll(clearDomains: true),
                    ),
                    ListTile(
                      leading: const Icon(Icons.file_open_outlined),
                      title: Text(tr('Импорт из файла')),
                      subtitle: const Text('TXT / JSON'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy ? null : importList,
                    ),
                    if (enabled &&
                        mode == SplitMode.include &&
                        addresses.isEmpty &&
                        domains.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          tr('Добавьте хотя бы одно правило для подключения.'),
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(tr('Правила применяются при следующем подключении.'),
                      style: Theme.of(context).textTheme.bodySmall),
                    if (enabled) ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(tr('Особенности маршрутизации'), style: Theme.of(context).textTheme.bodySmall),
                      children: [
                        if (addresses.isNotEmpty && !addresses.any((a) => a.contains(':')))
                          _routingNote('В списке нет IPv6. Для полного охвата сервиса могут понадобиться IPv6-адреса.'),
                        if (mode == SplitMode.include && addresses.isNotEmpty && domains.isEmpty)
                          _routingNote('В выборочном IP-режиме DNS может идти напрямую через обычную сеть. Для полного туннеля отключите раздельное туннелирование.'),
                        _routingNote('Доменные правила включают поддомены и действуют при распознавании имени. DNS и локальная сеть могут обрабатываться отдельно.'),
                      ],
                    ),
                  ],
                ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: busy ? const LinearProgressIndicator() : null,
    ),
  );
}
