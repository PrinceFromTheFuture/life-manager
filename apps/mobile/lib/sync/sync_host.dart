import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/sync/sync_controller.dart';

/// Starts sync for the life of the app. Holds no UI of its own.
class SyncHost extends ConsumerWidget {
  const SyncHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watching keeps the controller (and its timers and lifecycle observer)
    // alive; the phase itself is shown on the Account screen.
    ref.watch(syncControllerProvider);
    return child;
  }
}
