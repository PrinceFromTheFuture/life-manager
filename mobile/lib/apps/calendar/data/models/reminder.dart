import 'package:flutter/foundation.dart';

/// When an event speaks up before it starts: any number of leads, each a
/// notification in the shade and, with the screen off or locked, the
/// full-screen reminder.
@immutable
class Reminder {
  /// [leads] ascending and without repeats; [toggle] and [decode] keep it so.
  const Reminder(this.leads);

  static const Reminder none = Reminder([]);

  /// What every new event starts with.
  static const Reminder standard = Reminder([30, 1440]);

  /// Minutes before the start; 0 is at the start.
  final List<int> leads;

  bool get isOn => leads.isNotEmpty;

  bool has(int lead) => leads.contains(lead);

  /// The leads the form offers, in order.
  static const List<int> options = [0, 5, 10, 15, 30, 60, 120, 1440];

  Reminder toggle(int lead) {
    final next = {...leads};
    if (!next.remove(lead)) next.add(lead);
    return Reminder(next.toList()..sort());
  }

  /// "At the start", "10 min before", "1 hour before", "1 day before".
  static String describeLead(int minutes) =>
      minutes == 0 ? 'At the start' : '${_span(minutes)} before';

  static String _span(int minutes) {
    if (minutes % 1440 == 0) {
      final days = minutes ~/ 1440;
      return days == 1 ? '1 day' : '$days days';
    }
    if (minutes % 60 == 0) {
      final hours = minutes ~/ 60;
      return hours == 1 ? '1 hour' : '$hours hours';
    }
    return '$minutes min';
  }

  /// The form row: "None", "10 min before", "30 min, 1 day before",
  /// "At the start, 10 min before".
  String describe() {
    if (leads.isEmpty) return 'None';
    if (leads.length == 1) return describeLead(leads.single);
    final before = [for (final lead in leads) if (lead != 0) _span(lead)];
    return [
      if (has(0)) 'At the start',
      '${before.join(', ')} before',
    ].join(', ');
  }

  /// The stored form: "30,1440", or "" for none.
  String encode() => leads.join(',');

  /// A row from before reminders were stored reads as [standard].
  static Reminder decode(Object? raw) {
    if (raw is! String) return standard;
    final leads = {
      for (final part in raw.split(','))
        if (int.tryParse(part.trim()) case final lead? when lead >= 0) lead,
    }.toList()
      ..sort();
    return Reminder(leads);
  }

  @override
  bool operator ==(Object other) => other is Reminder && listEquals(other.leads, leads);

  @override
  int get hashCode => Object.hashAll(leads);
}
