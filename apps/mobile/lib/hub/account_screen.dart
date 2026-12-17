import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';
import 'package:image_picker/image_picker.dart';

import 'package:shopping_list/apps/calendar/reminders/reminder_service.dart';
import 'package:shopping_list/apps/home/data/portrait_store.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/apps/receipts/data/accountant_desk.dart';
import 'package:shopping_list/apps/receipts/state/providers.dart';
import 'package:shopping_list/core/backup/app_backup.dart';
import 'package:shopping_list/core/backup/auto_backup.dart';
import 'package:shopping_list/core/backup/backup_copy_store.dart';
import 'package:shopping_list/core/backup/backup_picker.dart';
import 'package:shopping_list/core/design/night_theme.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/providers.dart';
import 'package:shopping_list/core/settings/api_keys.dart';
import 'package:shopping_list/sync/sync_controller.dart';
import 'package:shopping_list/sync/sync_screen.dart';

/// Account and settings.
class AccountScreen extends ConsumerWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Theme(
      data: nightTheme(Theme.of(context)),
      child: Builder(builder: (context) {
        final palette = context.thermal;

        return Scaffold(
          backgroundColor: palette.paper,
          appBar: AppBar(title: const Text('Account')),
          body: ListView(
            padding: const EdgeInsets.only(bottom: Space.xxl),
            children: [
              const _PortraitSetting(),
              const _SyncEntry(),
              if (ReminderService.supported) const _ReminderSection(),
              Padding(
                padding:
                    const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.md),
                child: Text(
                  'RECEIPT SCANNING',
                  style: Type.eyebrow.copyWith(color: palette.faded),
                ),
              ),
              for (final kind in ApiKeyKind.values) _KeyRow(kind: kind),
              const SizedBox(height: Space.xl),
              Padding(
                padding:
                    const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.md),
                child: Text(
                  'ACCOUNTANT',
                  style: Type.eyebrow.copyWith(color: palette.faded),
                ),
              ),
              const _DeskRow(),
              const SizedBox(height: Space.xl),
              Padding(
                padding:
                    const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.md),
                child: Text(
                  'YOUR DATA',
                  style: Type.eyebrow.copyWith(color: palette.faded),
                ),
              ),
              const _BackupSection(),
            ],
          ),
        );
      }),
    );
  }
}

/// What Android lets calendar reminders do, and the way to let them.
class _ReminderSection extends ConsumerStatefulWidget {
  const _ReminderSection();

  @override
  ConsumerState<_ReminderSection> createState() => _ReminderSectionState();
}

class _ReminderSectionState extends ConsumerState<_ReminderSection>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Every grant but the notification prompt happens on an Android page;
  /// coming back from it is when the answer is known.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed)
      ref.invalidate(reminderAccessProvider);
  }

  Future<void> _allow(
      Future<void> Function(ReminderService service) ask) async {
    await ask(ref.read(reminderServiceProvider));
    ref.invalidate(reminderAccessProvider);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final access = ref.watch(reminderAccessProvider).valueOrNull;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.md),
            child: Text(
              'REMINDERS',
              style: Type.eyebrow.copyWith(color: palette.faded),
            ),
          ),
          _AccessRow(
            label: 'Notifications',
            on: access?.notifications,
            onTap: () => _allow((s) => s.allowNotifications()),
          ),
          _AccessRow(
            label: 'Full screen',
            on: access?.fullScreen,
            onTap: () => _allow((s) => s.allowFullScreen()),
          ),
          _AccessRow(
            label: 'On the minute',
            on: access?.exact,
            onTap: () => _allow((s) => s.allowExact()),
          ),
        ],
      ),
    );
  }
}

class _AccessRow extends StatelessWidget {
  const _AccessRow({
    required this.label,
    required this.on,
    required this.onTap,
  });

  final String label;

  /// Null while it is being read.
  final bool? on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final off = on == false;

    return Semantics(
      button: off,
      label: '$label, ${on == null ? '' : (off ? 'off' : 'on')}',
      excludeSemantics: true,
      child: InkWell(
        onTap: off ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.lg,
            vertical: Space.md + 2,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label,
                        style: Type.item.copyWith(color: palette.print)),
                  ],
                ),
              ),
              const SizedBox(width: Space.md),
              if (on != null)
                Text(
                  off ? 'ALLOW' : 'ON',
                  style: Type.eyebrow.copyWith(
                    color: off ? palette.print : palette.carbon,
                  ),
                ),
              if (off) ...[
                const SizedBox(width: Space.xs),
                SolarIcon(SolarIcons.AltArrowRight,
                    size: 18, color: palette.print),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PortraitSetting extends ConsumerWidget {
  const _PortraitSetting();

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 85,
      );
      if (picked == null) return;
      final file = await ref.read(portraitStoreProvider).save(picked.path);
      PaintingBinding.instance.imageCache.evict(FileImage(file));
      ref.invalidate(portraitProvider);
    } on Exception catch (e) {
      if (!context.mounted) return;
      showPaperSnack(
        context,
        message: "Couldn't load that photo. Try another one. ($e)",
      );
    }
  }

  Future<void> _clear(WidgetRef ref, File file) async {
    PaintingBinding.instance.imageCache.evict(FileImage(file));
    await ref.read(portraitStoreProvider).clear();
    ref.invalidate(portraitProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final file = ref.watch(portraitProvider).valueOrNull;

    return Padding(
      padding:
          const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.xl),
      child: Row(
        children: [
          ClipOval(
            child: SizedBox(
              width: 64,
              height: 64,
              child: file == null
                  ? const ColoredBox(
                      color: HomePalette.tile,
                      child: Center(
                        child: SolarIcon(
                          SolarIcons.User,
                          weight: SolarIconWeight.linear,
                          color: HomePalette.mist,
                          size: 26,
                        ),
                      ),
                    )
                  : Image.file(file, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: Space.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Photo', style: Type.item.copyWith(color: palette.print)),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => _pick(context, ref),
                      style:
                          TextButton.styleFrom(foregroundColor: palette.print),
                      child: Text(file == null ? 'Add' : 'Change'),
                    ),
                    if (file != null)
                      TextButton(
                        onPressed: () => _clear(ref, file),
                        style: TextButton.styleFrom(
                            foregroundColor: palette.print),
                        child: const Text('Remove'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyRow extends ConsumerWidget {
  const _KeyRow({required this.kind});

  final ApiKeyKind kind;

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    final palette = context.thermal;

    final saved = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        backgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        titleTextStyle:
            Type.display.copyWith(fontSize: 20, color: palette.print),
        title: Text(kind.label),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              // Not obscured: you are pasting a long opaque string and need to
              // see whether it arrived intact. It is only on screen while this
              // dialog is open, and is never shown again afterwards.
              style: Type.mono.copyWith(color: palette.print),
              decoration: const InputDecoration(hintText: 'Paste the key'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Save key'),
          ),
        ],
      ),
    );

    if (saved ?? false) {
      await ref.read(apiKeyStoreProvider).write(kind, controller.text);
      ref.invalidate(apiKeyPresenceProvider);
    }
    controller.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final presence = ref.watch(apiKeyPresenceProvider);
    final isSet = presence.valueOrNull?[kind] ?? false;

    return Column(
      children: [
        InkWell(
          onTap: () => _edit(context, ref),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.md + 2,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        kind.label,
                        style: Type.item.copyWith(color: palette.print),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Space.md),
                // States what is true rather than showing a masked value:
                // there is nothing useful to see in ●●●●●●.
                Text(
                  isSet ? 'SET' : 'NOT SET',
                  style: Type.eyebrow.copyWith(
                    color: isSet ? palette.carbon : palette.faded,
                  ),
                ),
                if (isSet)
                  IconButton(
                    icon: const SolarIcon(SolarIcons.CloseCircle, size: 18),
                    tooltip: 'Remove key',
                    onPressed: () async {
                      await ref.read(apiKeyStoreProvider).clear(kind);
                      ref.invalidate(apiKeyPresenceProvider);
                    },
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DeskRow extends ConsumerWidget {
  const _DeskRow();

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final current = ref.read(accountantDeskOriginProvider).valueOrNull ??
        AccountantDesk.hostedOrigin;
    final controller = TextEditingController(text: current);
    final palette = context.thermal;

    final saved = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        backgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        titleTextStyle:
            Type.display.copyWith(fontSize: 20, color: palette.print),
        title: const Text('Accountant desk'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Clear the field to use the hosted desk again.',
              style: Type.caption.copyWith(color: palette.faded),
            ),
            const SizedBox(height: Space.md),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              style: Type.mono.copyWith(color: palette.print),
              decoration: const InputDecoration(
                hintText: AccountantDesk.hostedOrigin,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved ?? false) {
      await ref
          .read(apiKeyStoreProvider)
          .writeNamed(AccountantDesk.storageKey, controller.text);
      ref.invalidate(accountantDeskOriginProvider);
    }
    controller.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final origin = ref.watch(accountantDeskOriginProvider).valueOrNull ??
        AccountantDesk.hostedOrigin;
    final overridden = origin != AccountantDesk.hostedOrigin;

    return InkWell(
      onTap: () => _edit(context, ref),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md + 2,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Desk address',
                    style: Type.item.copyWith(color: palette.print),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    origin,
                    style: Type.caption.copyWith(color: palette.faded),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Text(
              overridden ? 'OVERRIDE' : 'HOSTED',
              style: Type.eyebrow.copyWith(
                color: overridden ? palette.carbon : palette.faded,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Export and restore of the on-device record.
class _BackupSection extends ConsumerStatefulWidget {
  const _BackupSection();

  @override
  ConsumerState<_BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends ConsumerState<_BackupSection> {
  bool _busy = false;

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final keys = await ref.read(apiKeyStoreProvider).exportAll();
      await AppBackup(
        ref.read(databaseProvider),
        ref.read(imageStoreProvider),
        keys: keys,
      ).share();
    } on Exception catch (e) {
      if (!mounted) return;
      showPaperSnack(context, message: 'Could not export: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final palette = context.thermal;
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        backgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        titleTextStyle:
            Type.display.copyWith(fontSize: 20, color: palette.print),
        contentTextStyle: Type.body.copyWith(color: palette.print),
        title: const Text('Replace everything on this phone?'),
        content: const Text(
          'Lists, expenses, trips, gym, receipt photos and scanning keys will '
          'be overwritten by the backup. The app will close; open it again and '
          'the copy is what you will see.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep what is here'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Choose a backup'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final path = await const BackupPicker().pickZip();
      if (path == null) return;
      await applyRestoredCopy(ref, await File(path).readAsBytes());
    } on Exception catch (e) {
      if (!mounted) return;
      showPaperSnack(context, message: 'Could not restore: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _DataRow(
          label: 'Export a copy',
          enabled: !_busy,
          onTap: _export,
        ),
        _DataRow(
          label: 'Restore a copy',
          enabled: !_busy,
          onTap: _restore,
        ),
        const _LocalCopiesRow(),
      ],
    );
  }
}

Future<void> applyRestoredCopy(WidgetRef ref, Uint8List bytes) async {
  AppBackup.inspect(bytes);

  final database = ref.read(databaseProvider);
  final images = ref.read(imageStoreProvider);
  final livePath = database.path;
  final documents = await images.documentsRoot();

  await AppBackup.restore(
    zipBytes: bytes,
    liveDbPath: livePath,
    documentsRoot: documents,
    closeLive: database.close,
    restoreKeys: ref.read(apiKeyStoreProvider).importAll,
  );
  exit(0);
}

class _LocalCopiesRow extends ConsumerWidget {
  const _LocalCopiesRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copies = ref.watch(backupCopiesProvider).valueOrNull ?? const [];
    final last = copies.isEmpty ? null : copies.first;
    final subtitle = last == null
        ? 'None yet. One will be written while Spindle is open.'
        : copies.length == 1
            ? 'One copy · latest ${_when(last)}'
            : '${copies.length} copies · latest ${_when(last)}';

    return _DataRow(
      label: 'Copies in Download/Spindle',
      subtitle: subtitle,
      enabled: copies.isNotEmpty,
      onTap: () => _open(context, ref, copies),
    );
  }

  static String _when(BackupCopy copy) {
    final match =
        RegExp(r'spindle_(\d{4}-\d{2}-\d{2})_(\d{6})').firstMatch(copy.name);
    if (match == null) return copy.name;
    final time = match.group(2)!;
    return '${match.group(1)} ${time.substring(0, 2)}:${time.substring(2, 4)}';
  }

  static Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    List<BackupCopy> copies,
  ) async {
    final palette = context.thermal;
    final chosen = await showDialog<BackupCopy>(
      context: context,
      useRootNavigator: false,
      builder: (context) => SimpleDialog(
        backgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          'Copies on this phone',
          style: Type.display.copyWith(fontSize: 20, color: palette.print),
        ),
        children: [
          for (final copy in copies)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(copy),
              child: Text(
                _when(copy),
                style: Type.item.copyWith(color: palette.print),
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !context.mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        backgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        titleTextStyle:
            Type.display.copyWith(fontSize: 20, color: palette.print),
        contentTextStyle: Type.body.copyWith(color: palette.print),
        title: const Text('Replace everything on this phone?'),
        content: const Text(
          'Lists, expenses, trips, gym, receipt photos and scanning keys will '
          'be overwritten by this copy. The app will close; open it again and '
          'the copy is what you will see.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep what is here'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Restore this copy'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      final bytes = await ref.read(backupCopyStoreProvider).read(chosen);
      await applyRestoredCopy(ref, bytes);
    } on Exception catch (e) {
      if (!context.mounted) return;
      showPaperSnack(context, message: 'Could not restore: $e');
    }
  }
}

class _DataRow extends StatelessWidget {
  const _DataRow({
    required this.label,
    this.subtitle,
    required this.onTap,
    required this.enabled,
  });

  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;

    return InkWell(
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md + 2,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: Type.item.copyWith(color: palette.print)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: Type.caption.copyWith(color: palette.faded),
                    ),
                  ],
                ],
              ),
            ),
            SolarIcon(
              SolarIcons.AltArrowRight,
              size: 18,
              color: enabled ? palette.faded : palette.perforation,
            ),
          ],
        ),
      ),
    );
  }
}

/// Sync, Google calendars and the accountant desk live on their own screen.
class _SyncEntry extends ConsumerWidget {
  const _SyncEntry();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final phase = ref.watch(syncControllerProvider);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.lg),
      leading: const SolarIcon(SolarIcons.Refresh, size: 22),
      title: Text('Sync & calendars', style: Type.item.copyWith(color: palette.print)),
      subtitle: Text(
        switch (phase) {
          SyncPhase.unpaired => 'Not paired',
          SyncPhase.syncing => 'Syncing…',
          SyncPhase.failed => 'Last sync failed',
          SyncPhase.idle => 'Up to date',
        },
        style: Type.caption.copyWith(color: palette.faded),
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SyncScreen()),
      ),
    );
  }
}
