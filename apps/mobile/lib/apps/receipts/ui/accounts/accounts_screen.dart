import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';

import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/apps/receipts/data/expense_repository.dart';
import 'package:shopping_list/apps/receipts/data/finance/ledger.dart';
import 'package:shopping_list/apps/receipts/data/models/account_view.dart';
import 'package:shopping_list/apps/receipts/state/providers.dart';
import 'package:shopping_list/apps/receipts/ui/accounts/account_detail_screen.dart';
import 'package:shopping_list/apps/receipts/ui/accounts/accounts_setup_drawer.dart';
import 'package:shopping_list/apps/receipts/ui/accounts/change_chip.dart';
import 'package:shopping_list/apps/receipts/ui/accounts/glass_passbook.dart';
import 'package:shopping_list/apps/receipts/ui/accounts/ledger_entry_row.dart';
import 'package:shopping_list/apps/receipts/ui/accounts/views_drawer.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/design/widgets/count_up_money.dart';

/// What you have, as frosted passbook pages with the ledger of the page
/// you are looking at printed underneath.
class AccountsSection extends ConsumerStatefulWidget {
  const AccountsSection({super.key});

  @override
  ConsumerState<AccountsSection> createState() => _AccountsSectionState();
}

class _AccountsSectionState extends ConsumerState<AccountsSection> {
  late final PageController _pages = PageController(viewportFraction: 0.88);
  int _page = 0;
  int? _viewId;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final standings = ref.watch(accountStandingsProvider);
    final views = ref.watch(accountViewsProvider).valueOrNull ?? const [];
    final activeId = ref.watch(activeAccountViewIdProvider).valueOrNull;
    final view = viewById(views, activeId);

    ref.listen<AsyncValue<int?>>(activeAccountViewIdProvider, (prev, next) {
      if (next.valueOrNull == _viewId) return;
      _viewId = next.valueOrNull;
      _page = 0;
      if (_pages.hasClients) _pages.jumpToPage(0);
    });

    return CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(child: _AccountsBalance()),
        ...standings.when(
          loading: () => const [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            ),
          ],
          error: (e, _) => [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(Space.lg),
                  child: Text(
                    '$e',
                    style: Type.caption.copyWith(color: palette.faded),
                  ),
                ),
              ),
            ),
          ],
          data: (all) {
            final items = standingsInView(all, view, forHeadline: false);
            if (items.isEmpty) {
              return [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: view == null ? const _NoAccounts() : const _EmptyView(),
                ),
              ];
            }
            final index = _page.clamp(0, items.length - 1);
            final selected = items[index];
            final reduce = MediaQuery.disableAnimationsOf(context);

            return [
              SliverToBoxAdapter(
                child: _Enter(
                  reduce: reduce,
                  child: SizedBox(
                    height: 188,
                    child: PageView.builder(
                      controller: _pages,
                      padEnds: false,
                      itemCount: items.length,
                      onPageChanged: (i) => setState(() => _page = i),
                      itemBuilder: (context, i) {
                        return Padding(
                          padding: EdgeInsets.only(
                            left: i == 0 ? Space.lg : Space.sm,
                            right: Space.sm,
                          ),
                          child: _StandingCard(standing: items[i]),
                        );
                      },
                    ),
                  ),
                ),
              ),
              if (items.length > 1)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: Space.md),
                    child: _PageMarks(count: items.length, index: index),
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.lg,
                    Space.lg,
                    Space.lg,
                    Space.sm,
                  ),
                  child: Text(
                    'LEDGER',
                    style: Type.eyebrow.copyWith(color: palette.faded),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: AnimatedSwitcher(
                  duration: reduce ? Duration.zero : Motion.settle,
                  switchInCurve: Motion.heat,
                  child: _AccountLedger(
                    key: ValueKey('ledger-${selected.account.id}'),
                    accountId: selected.account.id!,
                  ),
                ),
              ),
            ];
          },
        ),
      ],
    );
  }
}

/// What you have, and what the cards are about to take.
///
/// It scrolls with the cards. A headline pinned above them left the ledger a
/// short strip at the bottom of the screen.
class _AccountsBalance extends ConsumerWidget {
  const _AccountsBalance();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final all = ref.watch(accountStandingsProvider).valueOrNull;
    final views = ref.watch(accountViewsProvider).valueOrNull ?? const [];
    final activeId = ref.watch(activeAccountViewIdProvider).valueOrNull;
    final view = viewById(views, activeId);

    // Retired accounts are still listed below, but they are not money you have.
    final standings = all == null
        ? null
        : standingsInView(all, view, forHeadline: true);

    final real = ref.watch(realBalancesProvider).valueOrNull ?? false;
    final onHand = standings?.fold<int>(
          0,
          (sum, s) => sum + s.shownMinor(real: real),
        ) ??
        0;
    final today =
        standings?.fold<int>(0, (sum, s) => sum + s.todayDeltaMinor) ?? 0;
    final label = view == null ? 'ON HAND' : view.name.toUpperCase();

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.lg,
        Space.xl,
        Space.lg,
        Space.lg,
      ),
      child: Semantics(
        button: true,
        label: 'View: ${view?.name ?? AccountView.allLabel}. Change view.',
        child: InkWell(
          onTap: () => openAccountViewsDrawer(context),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Type.eyebrow.copyWith(color: palette.faded),
                      ),
                    ),
                    const SizedBox(width: Space.xs),
                    const SolarIcon(
                      SolarIcons.AltArrowDown,
                      weight: SolarIconWeight.linear,
                      size: 14,
                      color: HomePalette.mist,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: standings == null
                      ? Text(
                          '—',
                          style: Type.totalDisplay.copyWith(
                            color: palette.print,
                            fontSize: 48,
                            fontFamily: Fonts.display,
                          ),
                        )
                      : CountUpMoney(
                          amountMinor: onHand,
                          style: Type.totalDisplay.copyWith(
                            color: palette.print,
                            fontFamily: Fonts.display,
                            fontSize: 48,
                          ),
                        ),
                ),
                if (standings != null)
                  ChangeChip(deltaMinor: today, balanceMinor: onHand),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StandingCard extends ConsumerWidget {
  const _StandingCard({required this.standing});

  final AccountStanding standing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountId = standing.account.id!;
    final lines = ref.watch(accountLedgerProvider(accountId)).valueOrNull;
    final today = _todayMoves(lines ?? const []);

    return GlassPassbook(
      standing: standing,
      inMinor: today.inMinor,
      outMinor: today.outMinor,
      onOpen: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AccountDetailScreen(accountId: accountId),
        ),
      ),
    );
  }
}

class _AccountLedger extends ConsumerWidget {
  const _AccountLedger({super.key, required this.accountId});

  final int accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final lines = ref.watch(accountLedgerProvider(accountId));

    return lines.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.lg),
          child: Text('$e', style: Type.caption.copyWith(color: palette.faded)),
        ),
      ),
      data: (entries) {
        if (entries.isEmpty) return const _NoEntries();
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.xxl),
          child: Column(
            children: [
              for (final line in entries) LedgerEntryRow(line: line),
            ],
          ),
        );
      },
    );
  }
}

class _Enter extends StatelessWidget {
  const _Enter({required this.child, required this.reduce});

  final Widget child;
  final bool reduce;

  @override
  Widget build(BuildContext context) {
    if (reduce) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.settle,
      curve: Motion.heat,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

({int inMinor, int outMinor}) _todayMoves(List<LedgerLine> lines) {
  final now = DateTime.now();
  final start = DateTime(now.year, now.month, now.day);
  var inMinor = 0;
  var outMinor = 0;
  for (final line in Ledger.movement(lines)) {
    if (line.entry.occurredAt.isBefore(start)) continue;
    final amount = line.entry.amountMinor;
    if (amount > 0) inMinor += amount;
    if (amount < 0) outMinor += -amount;
  }
  return (inMinor: inMinor, outMinor: outMinor);
}

class _PageMarks extends StatelessWidget {
  const _PageMarks({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          AnimatedContainer(
            duration: Motion.quick,
            width: i == index ? 14 : 6,
            height: 6,
            decoration: BoxDecoration(
              borderRadius: Radii.media,
              color: i == index ? palette.print : palette.perforation,
            ),
          ),
        ],
      ],
    );
  }
}

class _NoAccounts extends StatelessWidget {
  const _NoAccounts();

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: Space.lg),
            Text(
              'No accounts yet.',
              style: Type.display.copyWith(color: palette.print, fontSize: 28),
            ),
            const SizedBox(height: Space.md),
            Text(
              'Add the account your money actually sits in. Payment methods '
              'hang off it.',
              style: Type.body.copyWith(color: palette.faded),
            ),
            const SizedBox(height: Space.lg),
            OutlinedButton(
              onPressed: () => openAddAccountDrawer(context),
              child: const Text('Add an account'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView();

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: Space.lg),
            Text(
              'Nothing in this view.',
              style: Type.display.copyWith(color: palette.print, fontSize: 28),
            ),
            const SizedBox(height: Space.md),
            Text(
              'Edit the view and pick the accounts it should add up.',
              style: Type.body.copyWith(color: palette.faded),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoEntries extends StatelessWidget {
  const _NoEntries();

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return Padding(
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: Space.lg),
          Text(
            'Nothing has moved yet.',
            style: Type.display.copyWith(color: palette.print, fontSize: 24),
          ),
          const SizedBox(height: Space.md),
          Text(
            'Every slip paid from this account writes a line here, and so does '
            'every correction.',
            style: Type.body.copyWith(color: palette.faded),
          ),
        ],
      ),
    );
  }
}
