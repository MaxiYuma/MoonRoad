import '../models/profile.dart';
import '../storage/profile_store.dart';
import 'subscription_service.dart';

Set<String> subscriptionSources(ProfileSnapshot snapshot) => snapshot.profiles
    .map((p) => p.subscriptionUrl).whereType<String>().toSet();

/// Attach exact duplicate static keys only when the user explicitly imports
/// their source. Never transfer ownership from another subscription.
ProfileSnapshot importSubscription(ProfileSnapshot current, String input,
    ImportResult result, DateTime now) {
  final source = validateSubscriptionUrl(input);
  if (result.profiles.isEmpty) {
    throw const FormatException('В подписке нет поддерживаемых VLESS-профилей.');
  }
  final incoming = {for (final p in result.profiles) p.link: p};
  final next = <MoonRoadProfile>[];
  for (final p in current.profiles) {
    if (incoming.remove(p.link) != null) {
      if (p.subscriptionUrl != null && p.subscriptionUrl != source) {
        throw const FormatException('Профиль уже связан с другой подпиской.');
      }
      next.add(p.fromSubscription(source, now));
    } else {
      next.add(p);
    }
  }
  next.addAll(incoming.values.map((p) => p.fromSubscription(source, now)));
  _checkLimit(next);
  return ProfileSnapshot(next, current.selectedLink);
}

/// Replace one source only. All other profiles are preserved. A partial
/// response must not delete existing keys. Exact duplicates across sources
/// are rejected rather than silently changing ownership.
ProfileSnapshot refreshSubscription(ProfileSnapshot current, String input,
    ImportResult result, DateTime now) {
  final source = validateSubscriptionUrl(input);
  final old = current.profiles.where((p) => p.subscriptionUrl == source).toList();
  if (old.isEmpty) {
    throw const FormatException('VLESS-ключи не обновляются. Для обновления используйте подписку.');
  }
  if (result.incomplete || result.profiles.isEmpty) {
    throw const FormatException('Подписка получена не полностью. Старые профили сохранены.');
  }
  final others = current.profiles.where((p) => p.subscriptionUrl != source)
      .map((p) => p.link).toSet();
  if (result.profiles.any((p) => others.contains(p.link))) {
    throw const FormatException('Подписка содержит профиль из другого источника.');
  }
  final replacement = result.profiles.map((p) => p.fromSubscription(source, now)).toList();
  final next = <MoonRoadProfile>[];
  var inserted = false;
  for (final p in current.profiles) {
    if (p.subscriptionUrl == source) {
      if (!inserted) {
        next.addAll(replacement);
        inserted = true;
      }
    } else {
      next.add(p);
    }
  }
  _checkLimit(next);
  var selected = current.selectedLink;
  final previous = current.selected;
  if (previous != null && previous.subscriptionUrl == source &&
      !replacement.any((p) => p.link == selected)) {
    // Only use a unique name match when it is unique on both sides. This
    // maps selection for the next connection; an existing tunnel is untouched.
    final matches = replacement.where((p) => p.name == previous.name).toList();
    final uniqueOld = old.where((p) => p.name == previous.name).length == 1;
    selected = matches.length == 1 && uniqueOld ? matches.single.link : replacement.first.link;
  }
  return ProfileSnapshot(next, selected);
}

void _checkLimit(List<MoonRoadProfile> profiles) {
  if (profiles.length > maxProfiles) {
    throw const FormatException('Максимум 100 профилей. Удалите ненужные.');
  }
}

/// No storage write until every requested source has been fetched and merged.
Future<ProfileSnapshot> refreshSources(ProfileSnapshot current, Set<String> sources,
    Future<ImportResult> Function(String) fetch,
    {DateTime Function()? clock}) async {
  var next = current;
  final elapsed = Stopwatch()..start();
  for (final source in sources) {
    if (elapsed.elapsed > const Duration(seconds: 60)) {
      throw const FormatException('Обновление подписок заняло слишком много времени.');
    }
    final result = await fetch(source);
    next = refreshSubscription(next, source, result, (clock ?? DateTime.now)());
  }
  return next;
}

/// Prepare all sources before writing. The UI holds its profile-write lock
/// across this entire operation. Never write if the snapshot became stale.
Future<ProfileSnapshot?> refreshAndSaveSources(ProfileSnapshot current,
    Set<String> sources, Future<ImportResult> Function(String) fetch,
    {required Future<void> Function(ProfileSnapshot) save,
    required bool Function() canCommit, DateTime Function()? clock}) async {
  if (sources.isEmpty || !subscriptionSources(current).containsAll(sources) ||
      !canCommit()) return null;
  final next = await refreshSources(current, sources, fetch, clock: clock);
  if (!canCommit()) return null;
  await save(next);
  return next;
}
