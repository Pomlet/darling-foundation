# NSCalendar day comparisons

Pomlet. Build nscalendar-day-comparisons.m against Foundation and run it under Darling (no window
server). It checks the macOS 10.9 comparisons by calendar unit (`startOfDayForDate:`,
`compareDate:toDate:toUnitGranularity:`, `isDate:equalToDate:toUnitGranularity:`, `isDate:inSameDayAsDate:`,
`isDateInToday:`, `isDateInYesterday:`, `isDateInTomorrow:`) against the documentation and the reference
implementation: day, hour, minute, second, nanosecond, week, month and year granularity in New York, a 23-hour day,
and today/yesterday/tomorrow on the Gregorian, current and autoupdating calendars.

Baseline: the methods are missing, so every `respondsTo` check fails. Candidate: zero failures.

Not tested: lunisolar leap months and repeated days; no supported calendar here repeats a day number.
