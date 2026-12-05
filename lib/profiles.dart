import 'l10n/strings.dart';

import 'package:material_ui/material_ui.dart';

import 'models/profile.dart';
import 'ui/desktop_ui_scale.dart';
export 'models/profile.dart';

// Presentation only: keep endpoint data in the profile for network operations.
String profileDisplayName(MoonRoadProfile profile) {
  final name = profile.name.trim();
  final normalized = name.toLowerCase();
  if (name.isEmpty ||
      normalized == profile.host.toLowerCase() ||
      normalized == profile.endpoint.toLowerCase()) {
    return tr('Без названия');
  }
  return profile.name;
}

String profileUpdatedLabel(MoonRoadProfile profile) {
  final time = profile.lastUpdatedAt?.toLocal();
  if (time == null) return '';
  String two(int value) => value.toString().padLeft(2, '0');
  final date = '${two(time.day)}.${two(time.month)}.${time.year}';
  return '${tr('Обновлено:')} $date ${two(time.hour)}:${two(time.minute)}';
}

class ProfilesPage extends StatelessWidget {
  final List<MoonRoadProfile> profiles;
  final MoonRoadProfile? selected;
  final bool busy;
  final bool refreshBusy;
  final bool refreshing;
  final Future<void> Function(String) onImport;
  final Future<void> Function(String) onSubscription;
  final Future<void> Function(MoonRoadProfile) onSelect;
  final Future<void> Function(MoonRoadProfile) onDelete;
  final Future<void> Function(MoonRoadProfile) onRefresh;
  final Future<void> Function() onRefreshAll;

  const ProfilesPage({
    super.key,
    required this.profiles,
    required this.selected,
    required this.busy,
    required this.refreshBusy,
    this.refreshing = false,
    required this.onImport,
    required this.onSubscription,
    required this.onSelect,
    required this.onDelete,
    required this.onRefresh,
    required this.onRefreshAll,
  });

  Future<void> _askImport(BuildContext context, bool subscription) async {
    var value = '';
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr(subscription ? 'Импорт подписки' : 'Добавить ключ')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (subscription)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  tr(
                    'Приложение отправит HTTPS-запрос по указанной ссылке. Адрес подписки будет сохранён в защищённом хранилище.',
                  ),
                ),
              ),
            TextField(
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (v) => value = v,
              decoration: InputDecoration(
                hintText: subscription ? 'https://…' : 'vless://…',
                labelText: tr('Ссылка'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, value),
            child: Text(tr(subscription ? 'Загрузить' : 'Импортировать')),
          ),
        ],
      ),
    );
    if (result == null || !context.mounted) return;
    if (subscription) {
      await onSubscription(result);
    } else {
      await onImport(result);
    }
  }

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: DesktopUiScale.of(context) * 520),
      child: Padding(
        padding: EdgeInsets.all(DesktopUiScale.of(context) * 16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Профили'),
                    style: const TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr(refreshing ? 'Обновление подписки…' : 'Обновить все подписки'),
                  icon: refreshing
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh),
                  onPressed: refreshBusy || !profiles.any((p) => p.subscriptionUrl != null)
                      ? null : onRefreshAll,
                ),
                PopupMenuButton<bool>(
                  enabled: !busy,
                  tooltip: tr('Добавить профиль'),
                  icon: Icon(
                    Icons.add_circle_outline,
                    size: DesktopUiScale.of(context) * 28,
                  ),
                  onSelected: (v) => _askImport(context, v),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: false, child: Text(tr('Ключ VLESS'))),
                    PopupMenuItem(
                      value: true,
                      child: Text(tr('HTTPS-подписка')),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: profiles.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.layers_outlined,
                            size: DesktopUiScale.of(context) * 48,
                          ),
                          const SizedBox(height: 12),
                          Text(tr('Нет профилей')),
                          const SizedBox(height: 12),
                          FilledButton.tonal(
                            onPressed: busy
                                ? null
                                : () => _askImport(context, false),
                            child: Text(tr('Добавить ключ')),
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => _askImport(context, true),
                            child: Text(tr('Импорт подписки')),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      itemCount: profiles.length,
                      itemBuilder: (context, i) {
                        final p = profiles[i];
                        final active = p.link == selected?.link;
                        return Card(
                          child: ListTile(
                            selected: active,
                            enabled: !busy || (!refreshBusy && p.subscriptionUrl != null),
                            leading: Icon(
                              active ? Icons.check_circle : Icons.public,
                            ),
                            title: Text(
                              profileDisplayName(p),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: p.lastUpdatedAt == null ? null : Text(
                              profileUpdatedLabel(p), maxLines: 1, overflow: TextOverflow.ellipsis,
                            ),
                            onTap: busy ? null : () => onSelect(p),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                tooltip: tr(p.subscriptionUrl == null ? 'VLESS-ключи не обновляются. Для обновления используйте подписку.' : 'Обновить профиль'),
                                icon: const Icon(Icons.refresh),
                                onPressed: refreshBusy || p.subscriptionUrl == null ? null : () => onRefresh(p),
                              ),
                              IconButton(
                              tooltip: tr('Удалить'),
                              icon: const Icon(Icons.delete_outline),
                              onPressed: busy
                                  ? null
                                  : () async {
                                      final confirmed = await showDialog<bool>(
                                        context: context,
                                        builder: (d) => AlertDialog(
                                          title: Text(tr('Удалить профиль?')),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(d, false),
                                              child: Text(tr('Отмена')),
                                            ),
                                            FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(d, true),
                                              child: Text(tr('Удалить')),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirmed == true &&
                                          context.mounted) {
                                        await onDelete(p);
                                      }
                                    },
                              ),
                            ]),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}
