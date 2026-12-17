import 'package:flutter/material.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/apps/receipts/data/models/account.dart';
import 'package:shopping_list/apps/receipts/state/providers.dart';
import 'package:shopping_list/apps/receipts/ui/accounts/payment_method_sheet.dart';
import 'package:shopping_list/apps/receipts/ui/register_keypad.dart';
import 'package:shopping_list/apps/receipts/ui/widgets/sheet_parts.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/design/widgets/multi_view_drawer.dart';

/// The two setup actions that almost never happen, so they do not live as
/// separate keys on the accounts page. One New button opens this chooser.
Future<void> openNewFinanceDrawer(BuildContext context) async {
  final accountId = await showMultiViewDrawer<int>(
    context: context,
    initial: 'new',
    views: {
      'new': const DrawerView(builder: _buildNew),
      'account': const DrawerView(builder: _buildAccount),
      'method': const DrawerView(builder: _buildMethod),
    },
  );
  if (accountId == null || !context.mounted) return;
  await PaymentMethodSheet.open(context, accountId: accountId);
}

/// The two setup actions that almost never happen, so they do not live on the
/// accounts page itself.
Widget _buildNew(BuildContext context) => const _NewThingChooser();

Widget _buildAccount(BuildContext context) => const _AddAccountDrawer();

Widget _buildMethod(BuildContext context) => const _PickAccountDrawer();

Future<void> openAddAccountDrawer(BuildContext context) {
  return showMultiViewDrawer<void>(
    context: context,
    initial: 'account',
    views: {'account': const DrawerView(builder: _buildAccount)},
  );
}

Future<void> openAddPaymentMethodDrawer(BuildContext context) async {
  final accountId = await showMultiViewDrawer<int>(
    context: context,
    initial: 'method',
    views: {'method': const DrawerView(builder: _buildMethod)},
  );
  if (accountId == null || !context.mounted) return;
  await PaymentMethodSheet.open(context, accountId: accountId);
}

class _NewThingChooser extends StatelessWidget {
  const _NewThingChooser();

  @override
  Widget build(BuildContext context) {
    final drawer = MultiViewDrawer.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const DrawerViewHeader(title: 'New'),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ChooserRow(
                icon: SolarIcons.SafeCircle,
                title: 'Account',
                caption: 'Bank, cash, a card you own.',
                onTap: () => drawer.push('account'),
              ),
              _ChooserRow(
                icon: SolarIcons.Card,
                title: 'Payment method',
                caption: 'A way of paying from an account.',
                onTap: () => drawer.push('method'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ChooserRow extends StatelessWidget {
  const _ChooserRow({
    required this.icon,
    required this.title,
    required this.caption,
    required this.onTap,
  });

  final SolarIconData icon;
  final String title;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.md),
        child: Row(
          children: [
            SolarIcon(icon, size: 22, color: palette.print),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Type.item.copyWith(color: palette.print)),
                  const SizedBox(height: 2),
                  Text(
                    caption,
                    style: Type.caption.copyWith(color: palette.faded),
                  ),
                ],
              ),
            ),
            SolarIcon(SolarIcons.AltArrowRight, color: palette.faded, size: 20),
          ],
        ),
      ),
    );
  }
}

class _AddAccountDrawer extends ConsumerStatefulWidget {
  const _AddAccountDrawer();

  @override
  ConsumerState<_AddAccountDrawer> createState() => _AddAccountDrawerState();
}

class _AddAccountDrawerState extends ConsumerState<_AddAccountDrawer> {
  static const _kinds = ['bank', 'cash', 'card', 'other'];

  final _name = TextEditingController();
  AmountEntry _opening = AmountEntry();
  String _kind = 'bank';
  bool _keypadOpen = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canSave => _name.text.trim().isNotEmpty && !_saving;

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    setState(() => _saving = true);
    try {
      final created =
          await ref.read(financeControllerProvider).addAccount(name, kind: _kind);
      final opening = _opening.agorot ?? 0;
      if (opening != 0) {
        await ref
            .read(financeControllerProvider)
            .setOpeningBalance(created.id!, opening);
      }
      if (mounted) Navigator.of(context).pop();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showPaperSnack(context, message: "That didn't save. Try again. ($e)");
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DrawerViewHeader(title: 'New account'),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
          SheetBlock(
            label: 'NAME',
            child: SheetField(
              controller: _name,
              hintText: 'Bank Leumi, Cash, …',
              onTap: () => setState(() => _keypadOpen = false),
            ),
          ),
          SheetBlock(
            label: 'KIND',
            child: Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                for (final kind in _kinds)
                  SheetChip(
                    label: switch (kind) {
                      'bank' => 'Bank',
                      'cash' => 'Cash',
                      'card' => 'Card',
                      _ => 'Other',
                    },
                    selected: kind == _kind,
                    onTap: () => setState(() {
                      _kind = kind;
                      _keypadOpen = false;
                    }),
                  ),
              ],
            ),
          ),
          Text('OPENING BALANCE',
              style: Type.eyebrow.copyWith(color: palette.faded)),
          SheetAmountRow(
            entry: _opening,
            active: _keypadOpen,
            onTap: () => setState(() => _keypadOpen = true),
          ),
          const SizedBox(height: Space.sm),
          if (_keypadOpen)
            RegisterKeypad(
              entry: _opening,
              onChanged: (next) => setState(() => _opening = next),
              onDone: () => setState(() => _keypadOpen = false),
            )
          else ...[
            if (!_canSave)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.sm),
                child: Text(
                  'Give the account a name',
                  style: Type.caption.copyWith(color: palette.faded),
                ),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _canSave ? _save : null,
                child: Text(_saving ? 'Saving…' : 'Add account'),
              ),
            ),
          ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Pick which account a new payment method will draw on, then hand off to
/// the existing editor. The editor is a full sheet because a credit card
/// still has a day grid and a limit keypad.
class _PickAccountDrawer extends ConsumerWidget {
  const _PickAccountDrawer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final accounts = (ref.watch(accountsProvider).valueOrNull ?? const [])
        .where((a) => a.archivedAt == null)
        .toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DrawerViewHeader(title: 'New payment method'),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'DRAWS ON',
                  style: Type.eyebrow.copyWith(color: palette.faded),
                ),
                const SizedBox(height: Space.sm),
                if (accounts.isEmpty)
                  Text(
                    'Add an account first. A card has to hang off something.',
                    style: Type.body.copyWith(color: palette.faded),
                  )
                else
                  for (final account in accounts) _AccountPick(account: account),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _AccountPick extends StatelessWidget {
  const _AccountPick({required this.account});

  final Account account;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return InkWell(
      onTap: () => Navigator.of(context).pop(account.id!),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.md),
        child: Row(
          children: [
            Expanded(
              child: Text(
                account.name,
                style: Type.item.copyWith(color: palette.print),
              ),
            ),
            SolarIcon(SolarIcons.AltArrowRight, color: palette.faded, size: 20),
          ],
        ),
      ),
    );
  }
}
