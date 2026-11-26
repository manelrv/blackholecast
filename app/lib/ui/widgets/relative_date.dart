import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';

/// [at] relative to [now] by local calendar day: "today" (also for a time
/// after now), "yesterday", "3 days ago" up to 6 days, then a short date
/// ("Nov 19"), with the year when it is not the current one.
String relativeDate(
  AppLocalizations l10n,
  String locale,
  DateTime at,
  DateTime now,
) {
  final local = at.toLocal();
  final today = now.toLocal();
  final day = DateTime(local.year, local.month, local.day);
  final start = DateTime(today.year, today.month, today.day);
  if (!day.isBefore(start)) return l10n.relativeToday;
  // Calendar arithmetic, not minus 24 h (DST): count back day by day.
  for (var days = 1; days < 7; days++) {
    if (day == DateTime(start.year, start.month, start.day - days)) {
      return days == 1 ? l10n.relativeYesterday : l10n.relativeDaysAgo(days);
    }
  }
  return local.year == today.year
      ? DateFormat.MMMd(locale).format(local)
      : DateFormat.yMMMd(locale).format(local);
}
