import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:shopping_list/core/design/night_theme.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/core/providers.dart';
import 'package:shopping_list/core/sync/sync_api.dart';
import 'package:shopping_list/core/sync/sync_engine.dart';
import 'package:shopping_list/core/sync/sync_store.dart';
import 'package:shopping_list/sync/sync_controller.dart';
import 'package:shopping_list/sync/sync_service.dart';

/// Google accounts and the accountant desk, as the server sees them.
final serverStatusProvider = FutureProvider.autoDispose<_ServerStatus?>((ref) async {
  final api = await ref.watch(syncCredentialsProvider).api();
  if (api == null) return null;
  final google = await api.googleStatus();
  Map<String, dynamic> desk;
  try {
    desk = ((await api.accountantStatus())['desk'] as Map?)?.cast<String, dynamic>() ?? const {};
  } on Object catch (e) {
    desk = {'ready': false, 'error': '$e'};
  }
  return _ServerStatus(
    googleConfigured: google['configured'] == true,
    accounts: [
      for (final a in (google['accounts'] as List? ?? const []).cast<Map<String, dynamic>>())
        (id: a['id'] as String, email: a['email'] as String? ?? '', error: a['lastError'] as String?, calendars: (a['calendars'] as num?)?.toInt() ?? 0),
    ],
    deskReady: desk['ready'] == true,
    deskNote: desk['error'] as String?,
  );
});

class _ServerStatus {
  const _ServerStatus({
    required this.googleConfigured,
    required this.accounts,
    required this.deskReady,
    this.deskNote,
  });

  final bool googleConfigured;
  final List<({String id, String email, String? error, int calendars})> accounts;
  final bool deskReady;
  final String? deskNote;
}

/// Sync, Google calendars and the accountant desk.
class SyncScreen extends ConsumerWidget {
  const SyncScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Theme(
      data: nightTheme(Theme.of(context)),
      child: Builder(builder: (context) {
        final palette = context.thermal;
        final status = ref.watch(syncStatusProvider);
        final phase = ref.watch(syncControllerProvider);

        Widget eyebrow(String text) => Padding(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.xl, Space.lg, Space.md),
              child: Text(text, style: Type.eyebrow.copyWith(color: palette.faded)),
            );

        return Scaffold(
          backgroundColor: palette.paper,
          appBar: AppBar(title: const Text('Sync')),
          body: status.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('$e')),
            data: (s) => RefreshIndicator(
              onRefresh: () async {
                await ref.read(syncControllerProvider.notifier).syncNow();
                ref.invalidate(serverStatusProvider);
              },
              child: ListView(
                padding: const EdgeInsets.only(bottom: Space.xxl),
                children: [
                  eyebrow('SERVER'),
                  if (!s.paired)
                    const _PairRow()
                  else ...[
                    _Line(
                      title: s.origin ?? '',
                      detail: switch (phase) {
                        SyncPhase.syncing => 'Syncing…',
                        SyncPhase.failed => 'Last sync failed: ${s.lastError ?? 'unknown error'}',
                        _ => s.lastSyncAt == null ? 'Not synced yet' : 'Synced ${_ago(s.lastSyncAt!)}',
                      },
                      action: TextButton(
                        onPressed: phase == SyncPhase.syncing
                            ? null
                            : () => ref.read(syncControllerProvider.notifier).syncNow(),
                        child: const Text('SYNC NOW'),
                      ),
                    ),
                    eyebrow('GOOGLE CALENDAR'),
                    const _GoogleSection(),
                    eyebrow('NEW EVENTS GO TO'),
                    if (s.calendars.isEmpty)
                      const _Line(title: 'No calendars yet', detail: 'Connect a Google account first.')
                    else
                      RadioGroup<String>(
                        groupValue: s.defaultCalendarUid,
                        onChanged: (uid) async {
                          final api = await ref.read(syncCredentialsProvider).api();
                          if (api == null || uid == null) return;
                          try {
                            await setDefaultCalendar(ref.read(databaseProvider).db, api, uid);
                            ref.invalidate(syncStatusProvider);
                          } on Object catch (e) {
                            if (context.mounted) showPaperSnack(context, message: '$e');
                          }
                        },
                        child: Column(
                          children: [
                            // Read-only calendars (holidays, shared views) can't
                            // take new events, so they are not offered.
                            for (final cal in s.calendars.where((c) => c.writable))
                              RadioListTile<String>(
                                value: cal.uid,
                                title: Text(cal.summary, style: Type.item.copyWith(color: palette.print)),
                                subtitle: Text(cal.accountEmail, style: Type.caption.copyWith(color: palette.faded)),
                              ),
                          ],
                        ),
                      ),
                    eyebrow('ACCOUNTANT'),
                    const _DeskSection(),
                    eyebrow('THIS PHONE'),
                    _Line(
                      title: 'Unpair',
                      detail: 'Stops syncing. Nothing is deleted here or on the server.',
                      action: TextButton(
                        onPressed: () async {
                          await ref.read(syncCredentialsProvider).forget();
                          ref.invalidate(syncStatusProvider);
                          await ref.read(syncControllerProvider.notifier).syncNow();
                        },
                        child: const Text('UNPAIR'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}

String _ago(DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

class _Line extends StatelessWidget {
  const _Line({required this.title, this.detail, this.action});

  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.sm),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Type.item.copyWith(color: palette.print)),
                if (detail != null) Text(detail!, style: Type.caption.copyWith(color: palette.faded)),
              ],
            ),
          ),
          if (action != null) action!,
        ],
      ),
    );
  }
}

/// Server address and a six-digit code from the server. The code is single
/// use and expires in 15 minutes; the long-lived token it is traded for goes
/// straight into secure storage.
class _PairRow extends ConsumerStatefulWidget {
  const _PairRow();

  @override
  ConsumerState<_PairRow> createState() => _PairRowState();
}

class _PairRowState extends ConsumerState<_PairRow> {
  final _origin = TextEditingController(text: SyncCredentials.defaultOrigin);
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _origin.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    setState(() => _busy = true);
    try {
      final origin = SyncApi.normalizeOrigin(_origin.text);
      final token = await SyncApi.claim(origin, _code.text.trim(), deviceName: 'Spindle phone');
      await ref.read(syncCredentialsProvider).save(origin: origin, token: token);
      // A fresh pairing re-sends every row and pulls the whole log again, so a
      // new server, or one restored from an older backup, ends up with
      // everything. The server's last-writer-wins check refuses stale copies.
      final db = ref.read(databaseProvider).db;
      await SyncStore(db).setState(SyncEngine.cursorKey, null);
      await db.update('sync_links', {'hash': ''});
      ref.invalidate(syncStatusProvider);
      await ref.read(syncControllerProvider.notifier).syncNow();
      ref.invalidate(syncStatusProvider);
    } on Object catch (e) {
      if (mounted) showPaperSnack(context, message: '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _origin,
            decoration: const InputDecoration(labelText: 'Server'),
            keyboardType: TextInputType.url,
            autocorrect: false,
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _code,
            decoration: const InputDecoration(labelText: 'Pairing code'),
            keyboardType: TextInputType.number,
            maxLength: 6,
          ),
          FilledButton(
            onPressed: _busy ? null : _pair,
            child: Text(_busy ? 'PAIRING…' : 'PAIR THIS PHONE'),
          ),
        ],
      ),
    );
  }
}

class _GoogleSection extends ConsumerWidget {
  const _GoogleSection();

  Future<void> _connect(BuildContext context, WidgetRef ref) async {
    final api = await ref.read(syncCredentialsProvider).api();
    if (api == null) return;
    try {
      // Sign-in happens in the browser, on Google's own page. The phone never
      // sees the password; the server only receives a refresh token.
      final url = await api.googleConnectUrl();
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } on Object catch (e) {
      if (context.mounted) showPaperSnack(context, message: '$e');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(serverStatusProvider);
    return server.when(
      loading: () => const _Line(title: 'Checking…'),
      error: (e, _) => _Line(title: 'Server unreachable', detail: '$e'),
      data: (s) {
        if (s == null) return const SizedBox.shrink();
        if (!s.googleConfigured) {
          return const _Line(
            title: 'Not set up on the server',
            detail: 'Add a Google OAuth client to the server first (see docs/OPERATIONS.md).',
          );
        }
        return Column(
          children: [
            for (final a in s.accounts)
              _Line(
                title: a.email,
                detail: a.error ?? '${a.calendars} calendars',
                action: TextButton(
                  onPressed: () async {
                    final api = await ref.read(syncCredentialsProvider).api();
                    if (api == null) return;
                    await api.disconnectGoogle(a.id);
                    ref.invalidate(serverStatusProvider);
                    await ref.read(syncControllerProvider.notifier).syncNow();
                  },
                  child: const Text('REMOVE'),
                ),
              ),
            _Line(
              title: s.accounts.isEmpty ? 'No accounts' : 'Add another account',
              action: TextButton(onPressed: () => _connect(context, ref), child: const Text('CONNECT')),
            ),
          ],
        );
      },
    );
  }
}

class _DeskSection extends ConsumerWidget {
  const _DeskSection();

  Future<void> _showQr(BuildContext context, WidgetRef ref) async {
    final api = await ref.read(syncCredentialsProvider).api();
    if (api == null) return;
    Uint8List? png;
    try {
      png = await api.deskQr();
    } on Object catch (e) {
      if (context.mounted) showPaperSnack(context, message: '$e');
      return;
    }
    if (!context.mounted) return;
    if (png == null) {
      showPaperSnack(context, message: 'No QR right now — the desk is either connected or still starting.');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Link the desk'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.memory(png!, width: 260, height: 260),
            const SizedBox(height: Space.md),
            const Text('Scan from WhatsApp → Linked devices on the phone that sends to the accountant.'),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('DONE'))],
      ),
    );
    ref.invalidate(serverStatusProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(serverStatusProvider);
    return server.when(
      loading: () => const _Line(title: 'Checking…'),
      error: (e, _) => _Line(title: 'Server unreachable', detail: '$e'),
      data: (s) => s == null
          ? const SizedBox.shrink()
          : _Line(
              title: s.deskReady ? 'WhatsApp connected' : 'WhatsApp not connected',
              detail: s.deskReady
                  ? 'Business slips are sent automatically when saved.'
                  : (s.deskNote ?? 'Business slips wait on the server until the desk is linked.'),
              action: s.deskReady
                  ? null
                  : TextButton(onPressed: () => _showQr(context, ref), child: const Text('SHOW QR')),
            ),
    );
  }
}
