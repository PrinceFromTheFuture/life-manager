import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';
import 'package:intl/intl.dart';

import 'package:shopping_list/apps/groceries/groceries_app.dart';
import 'package:shopping_list/apps/groceries/state/providers.dart';
import 'package:shopping_list/apps/gym/gym_app.dart';
import 'package:shopping_list/apps/gym/ui/record_set_screen.dart';
import 'package:shopping_list/apps/home/data/portrait_store.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/apps/home/ui/upcoming_card.dart';
import 'package:shopping_list/core/design/widgets/night_plate.dart';
import 'package:shopping_list/apps/receipts/receipts_app.dart';
import 'package:shopping_list/apps/receipts/state/providers.dart';
import 'package:shopping_list/apps/receipts/ui/expense_sheet.dart';
import 'package:shopping_list/core/app/mini_app_host.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/util/money.dart';
import 'package:shopping_list/hub/account_screen.dart';

/// What was spent since midnight, and how many slips that was.
final todaySpendProvider = FutureProvider<({int total, int count})>((ref) async {
  ref.watch(expensesProvider);
  final now = DateTime.now();
  final start = DateTime(now.year, now.month, now.day);
  final rows = await ref.watch(expenseRepositoryProvider).between(
        start,
        start.add(const Duration(days: 1)),
      );
  return (
    total: rows.fold<int>(0, (sum, expense) => sum + expense.amountMinor),
    count: rows.length,
  );
});

/// The black home, as a bento: what is next on the calendar beside the two
/// things done most often, then money beside the receipt camera — the one
/// lit tile, where the thumb already is.
class HomeView extends ConsumerWidget {
  const HomeView({super.key, this.onOpen});

  /// Shell index of an app. Null when this view is not inside the shell.
  final ValueChanged<int>? onOpen;

  static const double gap = 10;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spend = ref.watch(todaySpendProvider);
    final list = ref.watch(activeListProvider);
    final leftToBuy = list.valueOrNull?.items.where((item) => !item.isPicked).length;
    final tall = (MediaQuery.sizeOf(context).height * 0.5).clamp(300.0, 480.0);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: HomePalette.ground,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: ColoredBox(
        color: HomePalette.ground,
        child: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.lg),
            children: [
              const _Header(),
              const SizedBox(height: Space.xl),
              SizedBox(
                height: tall,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 2,
                      child: UpcomingCard(onTap: () => onOpen?.call(2)),
                    ),
                    const SizedBox(width: gap),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _ActionTile(
                              icon: SolarIcons.DumbbellLargeMinimalistic,
                              accent: const GymApp().ink.dark,
                              title: 'Record a set',
                              detail: 'Log what you lifted.',
                              onTap: () => openMiniApp(
                                context,
                                const GymApp(),
                                initialScreen: (_) => const RecordSetScreen(),
                                fullscreenDialog: true,
                              ),
                            ),
                          ),
                          const SizedBox(height: gap),
                          Expanded(
                            child: _ActionTile(
                              icon: SolarIcons.Bag,
                              accent: const GroceriesApp().ink.dark,
                              title: 'Add an item',
                              detail: leftToBuy == null
                                  ? 'Onto the grocery list.'
                                  : leftToBuy == 0
                                      ? 'The list is clear.'
                                      : '$leftToBuy still to buy.',
                              onTap: () => _addGrocery(context, ref),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: gap),
              SizedBox(
                height: 128,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 2,
                      child: _SpendTile(spend: spend, onTap: () => onOpen?.call(1)),
                    ),
                    const SizedBox(width: gap),
                    Expanded(
                      child: _ReceiptTile(
                        onTap: () => openMiniApp(
                          context,
                          const ReceiptsApp(),
                          initialScreen: (_) => const ExpenseSheet(),
                          fullscreenDialog: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _addGrocery(BuildContext context, WidgetRef ref) async {
  final name = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: HomePalette.tile,
    builder: (context) => const _AddItemSheet(),
  );
  if (name == null || name.trim().isEmpty) return;
  await ref.read(activeListProvider.notifier).addItem(name.trim());
}

class _Header extends StatelessWidget {
  const _Header();

  static const double _mark = 42;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const _Portrait(size: _mark),
        const SizedBox(width: Space.md),
        const Expanded(child: _Nameplate()),
        const SizedBox(width: Space.sm),
        NightPlate(
          icon: SolarIcons.Bell,
          size: _mark,
          label: 'Notifications',
          onTap: () {},
        ),
        const SizedBox(width: Space.sm),
        NightPlate(
          icon: SolarIcons.Settings,
          size: _mark,
          label: 'Settings',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const AccountScreen()),
          ),
        ),
      ],
    );
  }
}

class _Portrait extends ConsumerWidget {
  const _Portrait({required this.size});

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final portrait = ref.watch(portraitProvider).valueOrNull;

    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: portrait == null
            ? const ColoredBox(
                color: HomePalette.tile,
                child: Center(
                  child: SolarIcon(
                    SolarIcons.User,
                    weight: SolarIconWeight.linear,
                    color: HomePalette.mist,
                    size: 20,
                  ),
                ),
              )
            : Image.file(portrait, fit: BoxFit.cover),
      ),
    );
  }
}

class _Nameplate extends StatelessWidget {
  const _Nameplate();

  static String _greeting(int hour) {
    if (hour >= 5 && hour < 12) return 'Good morning';
    if (hour >= 12 && hour < 17) return 'Good afternoon';
    if (hour >= 17 && hour < 22) return 'Good evening';
    return 'Good night';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_greeting(now.hour)}  ·  ${DateFormat('EEE d MMM').format(now)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: Fonts.body,
            fontSize: 13,
            height: 1,
            letterSpacing: 0.1,
            fontWeight: FontWeight.w500,
            fontVariations: [FontVariation('wght', 500)],
            color: HomePalette.mist,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Amir Waisblay',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: Fonts.display,
            fontSize: 21,
            height: 1,
            letterSpacing: -0.4,
            fontWeight: FontWeight.w800,
            fontVariations: [
              FontVariation('wght', 700),
              FontVariation('wdth', 96),
            ],
            color: HomePalette.bone,
          ),
        ),
      ],
    );
  }
}

class _SpendTile extends StatelessWidget {
  const _SpendTile({required this.spend, required this.onTap});

  final AsyncValue<({int total, int count})> spend;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final data = spend.valueOrNull;
    final amount = data == null ? '—' : Money.format(data.total);
    final detail = data == null
        ? 'Today’s slips'
        : data.count == 0
            ? 'Nothing spent yet.'
            : data.count == 1
                ? 'On 1 slip.'
                : 'On ${data.count} slips.';

    return _Tile(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Expanded(child: Text('SPENT TODAY', style: _eyebrow)),
              SolarIcon(
                SolarIcons.ArrowRightUp,
                weight: SolarIconWeight.linear,
                color: HomePalette.mist,
                size: 16,
              ),
            ],
          ),
          const Spacer(),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              amount,
              maxLines: 1,
              style: const TextStyle(
                fontFamily: Fonts.mono,
                fontSize: 30,
                height: 1,
                letterSpacing: -1,
                fontWeight: FontWeight.w700,
                color: HomePalette.bone,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: _detail),
        ],
      ),
    );
  }
}

/// One thing done often enough to sit on the home, in its app's ink.
class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.accent,
    required this.title,
    required this.detail,
    required this.onTap,
  });

  final SolarIconData icon;
  final Color accent;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _Tile(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent.withValues(alpha: 0.16),
            ),
            alignment: Alignment.center,
            child: SolarIcon(icon, weight: SolarIconWeight.linear, color: accent, size: 20),
          ),
          const Spacer(),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: Fonts.body,
              fontSize: 15,
              height: 1.15,
              fontWeight: FontWeight.w600,
              fontVariations: [FontVariation('wght', 600)],
              color: HomePalette.bone,
            ),
          ),
          const SizedBox(height: 4),
          Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: _detail),
        ],
      ),
    );
  }
}

/// The one lit tile.
class _ReceiptTile extends StatelessWidget {
  const _ReceiptTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _Tile(
      onTap: onTap,
      color: HomePalette.bone,
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SolarIcon(
            SolarIcons.Camera,
            weight: SolarIconWeight.linear,
            color: HomePalette.ink,
            size: 24,
          ),
          Spacer(),
          Text(
            'Record a receipt',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: Fonts.body,
              fontSize: 15,
              height: 1.15,
              fontWeight: FontWeight.w700,
              fontVariations: [FontVariation('wght', 700)],
              color: HomePalette.ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.onTap, required this.child, this.color = HomePalette.tile});

  final VoidCallback onTap;
  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: child,
        ),
      ),
    );
  }
}

class _AddItemSheet extends StatefulWidget {
  const _AddItemSheet();

  @override
  State<_AddItemSheet> createState() => _AddItemSheetState();
}

class _AddItemSheetState extends State<_AddItemSheet> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.lg + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Add to the list',
            style: TextStyle(
              fontFamily: Fonts.display,
              fontSize: 22,
              height: 1.1,
              fontWeight: FontWeight.w700,
              fontVariations: [
                FontVariation('wght', 700),
                FontVariation('wdth', 92),
              ],
              color: HomePalette.bone,
            ),
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            style: const TextStyle(color: HomePalette.bone),
            cursorColor: HomePalette.bone,
            decoration: const InputDecoration(
              hintText: 'Milk, batteries, coffee',
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: Space.lg),
          FilledButton(
            onPressed: _submit,
            style: FilledButton.styleFrom(
              backgroundColor: HomePalette.bone,
              foregroundColor: HomePalette.ink,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
              ),
            ),
            child: const Text('Add item'),
          ),
          const SizedBox(height: Space.sm),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}

const _eyebrow = TextStyle(
  fontFamily: Fonts.mono,
  fontSize: 11,
  height: 1,
  letterSpacing: 1.4,
  fontWeight: FontWeight.w700,
  color: HomePalette.mist,
);

const _detail = TextStyle(
  fontFamily: Fonts.body,
  fontSize: 13,
  height: 1.2,
  fontWeight: FontWeight.w500,
  fontVariations: [FontVariation('wght', 500)],
  color: HomePalette.mist,
);

/// Kept so a direct open of the home mini-app still lands on this surface.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) => const HomeView();
}
