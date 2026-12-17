import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shopping_list/apps/receipts/ui/register_keypad.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';

// The keypad answered taps on the emulator but not from `adb input tap` or
// quick taps inside the expense sheet's scrollable: its InkWell keys lost the
// gesture arena to the sheet. Keys now react on pointer-down, so every touch
// that lands on a key counts.
void main() {
  Future<List<AmountEntry>> pumpPad(WidgetTester tester, {Widget Function(Widget pad)? wrap}) async {
    final seen = <AmountEntry>[];
    var entry = AmountEntry();
    late StateSetter rebuild;
    final pad = StatefulBuilder(builder: (context, setState) {
      rebuild = setState;
      return RegisterKeypad(
        entry: entry,
        onChanged: (next) {
          seen.add(next);
          rebuild(() => entry = next);
        },
        onDone: () {},
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ThermalPalette.light, Brightness.light),
        home: Scaffold(body: wrap == null ? Align(alignment: Alignment.bottomCenter, child: pad) : wrap(pad)),
      ),
    );
    return seen;
  }

  testWidgets('taps type an amount', (tester) async {
    final seen = await pumpPad(tester);
    for (final key in ['4', '5', '.', '9']) {
      await tester.tap(find.text(key));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(seen.last.display, '45.9');
  });

  testWidgets('keys still register inside a vertical scrollable (the expense sheet)', (tester) async {
    final seen = await pumpPad(
      tester,
      wrap: (pad) => ListView(children: [const SizedBox(height: 40), pad, const SizedBox(height: 800)]),
    );
    // A touch with a few pixels of drift: enough for the scrollable to claim
    // the gesture before a tap recognizer would have fired.
    final gesture = await tester.startGesture(tester.getCenter(find.text('7')));
    await gesture.moveBy(const Offset(0, 12));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(seen.map((e) => e.display), contains('7'));
  });

  testWidgets('holding backspace clears the amount', (tester) async {
    final seen = await pumpPad(tester);
    await tester.tap(find.text('1'));
    await tester.tap(find.text('2'));
    await tester.pump();
    final back = find.bySemanticsLabel(RegExp('[Bb]ack|[Dd]elete'));
    final gesture = await tester.startGesture(tester.getCenter(back.first));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.up();
    await tester.pump();
    expect(seen.last.isEmpty, isTrue);
  });
}
