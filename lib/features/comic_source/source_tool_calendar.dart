import 'package:flutter/material.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/foundation/translations.dart';

import 'source_tool.dart';

class SourceToolMonth extends StatelessWidget {
  const SourceToolMonth(this.calendar, {super.key});

  final SourceToolCalendar calendar;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final today = calendar.today;
    final days = DateUtils.getDaysInMonth(today.year, today.month);
    final weekStart = localizations.firstDayOfWeekIndex;
    final offset =
        (DateTime.utc(today.year, today.month).weekday - weekStart + 7) % 7;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _readTarget(
          context,
          Semantics(
            header: true,
            child: Text(
              'Check-in calendar'.tl,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
        Text(localizations.formatMonthYear(today)),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(14);
            if (constraints.maxWidth < 7 * (scale * 1.6 + 8)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var day = 1; day <= today.day; day++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: _readTarget(
                        context,
                        Text(_dayLabel(localizations, day)),
                      ),
                    ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  children: [
                    TableRow(
                      children: [
                        for (var weekday = 0; weekday < 7; weekday++)
                          ExcludeSemantics(
                            child: Center(
                              child: Text(
                                localizations.narrowWeekdays[(weekStart +
                                        weekday) %
                                    7],
                              ),
                            ),
                          ),
                      ],
                    ),
                    for (var week = 0; week < (offset + days + 6) ~/ 7; week++)
                      TableRow(
                        children: [
                          for (var weekday = 0; weekday < 7; weekday++)
                            _cell(
                              context,
                              localizations,
                              week * 7 + weekday - offset + 1,
                              days,
                            ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    _legend(Icons.check, 'Checked in'.tl),
                    _legend(Icons.horizontal_rule, 'Missed check-in'.tl),
                    _legend(Icons.more_horiz, 'No check-in data'.tl),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _cell(
    BuildContext context,
    MaterialLocalizations localizations,
    int day,
    int days,
  ) {
    if (day < 1 || day > days) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final isToday = day == calendar.today.day;
    final status = calendar.days[day];
    final done = status == SourceToolDay.checkedIn;
    return Semantics(
      label: _dayLabel(localizations, day),
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: done ? colors.primaryContainer : null,
          border: isToday ? Border.all(color: colors.primary) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Text(
              localizations.formatDecimal(day),
              style: TextStyle(
                fontWeight: isToday ? FontWeight.bold : FontWeight.normal,
                color: done
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
              ),
            ),
            SizedBox(
              height: 16,
              child: switch (status) {
                SourceToolDay.checkedIn => Icon(
                  Icons.check,
                  size: 16,
                  color: colors.onPrimaryContainer,
                ),
                SourceToolDay.missed => Icon(
                  Icons.horizontal_rule,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
                null =>
                  day <= calendar.today.day
                      ? Icon(
                          Icons.more_horiz,
                          size: 16,
                          color: colors.onSurfaceVariant,
                        )
                      : null,
              },
            ),
          ],
        ),
      ),
    );
  }

  String _dayLabel(MaterialLocalizations localizations, int day) {
    final today = calendar.today;
    final date = localizations.formatFullDate(
      DateTime.utc(today.year, today.month, day),
    );
    final status = switch (calendar.days[day]) {
      SourceToolDay.checkedIn => 'Checked in'.tl,
      SourceToolDay.missed => 'Missed check-in'.tl,
      null => day > today.day ? 'Upcoming'.tl : 'No check-in data'.tl,
    };
    return [date, if (day == today.day) 'Today'.tl, status].join(' · ');
  }

  Widget _legend(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16),
      const SizedBox(width: 4),
      Flexible(child: Text(label)),
    ],
  );

  Widget _readTarget(BuildContext context, Widget child) =>
      TvNavigation.enabledOf(context)
      ? TvFocusOutline(child: Focus(child: child))
      : child;
}
