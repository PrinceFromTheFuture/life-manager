import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/apps/gym/data/models/exercise.dart';
import 'package:shopping_list/apps/gym/data/models/exercise_kind.dart';
import 'package:shopping_list/apps/gym/data/models/muscle.dart';
import 'package:shopping_list/apps/gym/state/providers.dart';
import 'package:shopping_list/apps/gym/ui/muscle_figure.dart';
import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';

/// Name, how it is measured, and which muscles the figure lights.
class ExerciseEditScreen extends ConsumerStatefulWidget {
  const ExerciseEditScreen({super.key, required this.exercise});

  final Exercise exercise;

  static Future<void> open(BuildContext context, Exercise exercise) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ExerciseEditScreen(exercise: exercise),
      ),
    );
  }

  @override
  ConsumerState<ExerciseEditScreen> createState() =>
      _ExerciseEditScreenState();
}

class _ExerciseEditScreenState extends ConsumerState<ExerciseEditScreen> {
  late final TextEditingController _name;
  late ExerciseKind _kind;
  late List<Muscle> _primary;
  late List<Muscle> _secondary;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.exercise.name);
    _kind = widget.exercise.kind;
    _primary = [...widget.exercise.muscles];
    _secondary = [...widget.exercise.secondary];
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _cycle(Muscle muscle) {
    setState(() {
      if (_primary.contains(muscle)) {
        _primary.remove(muscle);
        _secondary.add(muscle);
      } else if (_secondary.contains(muscle)) {
        _secondary.remove(muscle);
      } else {
        _primary.add(muscle);
      }
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(gymControllerProvider).saveExercise(
            widget.exercise.copyWith(
              name: name,
              kind: _kind,
              muscles: _primary,
              secondary: _secondary,
            ),
          );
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

    return Scaffold(
      backgroundColor: palette.paper,
      appBar: AppBar(title: const Text('Exercise')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.xxl),
        children: [
          Row(
            children: [
              MuscleFigure(primary: _primary, secondary: _secondary, height: 120),
              const SizedBox(width: Space.lg),
              Expanded(
                child: TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  style: Type.itemLarge.copyWith(color: palette.print),
                  cursorColor: palette.carbon,
                  decoration: const InputDecoration(
                    hintText: 'Name',
                    filled: false,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.lg),
          Text('MEASURED AS', style: Type.eyebrow.copyWith(color: palette.faded)),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final kind in ExerciseKind.values)
                _Chip(
                  label: kind.label,
                  selected: kind == _kind,
                  onTap: () => setState(() => _kind = kind),
                ),
            ],
          ),
          if (_kind == ExerciseKind.assisted) ...[
            const SizedBox(height: Space.sm),
            Text(
              'Less assistance is the harder set.',
              style: Type.caption.copyWith(color: palette.faded),
            ),
          ],
          const SizedBox(height: Space.lg),
          Text('MUSCLES', style: Type.eyebrow.copyWith(color: palette.faded)),
          const SizedBox(height: Space.xs),
          Text(
            'Tap to focus. Tap again for a muscle that only helps.',
            style: Type.caption.copyWith(color: palette.faded),
          ),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final muscle in Muscle.values)
                _Chip(
                  label: muscle.label,
                  selected: _primary.contains(muscle),
                  dim: _secondary.contains(muscle),
                  onTap: () => _cycle(muscle),
                ),
            ],
          ),
          const SizedBox(height: Space.xl),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.dim = false,
  });

  final String label;
  final bool selected;
  final bool dim;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.thermal;
    final fill = selected ? palette.carbon : HomePalette.tile;
    final text = selected
        ? palette.paper
        : dim
            ? palette.carbon
            : palette.faded;
    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 10),
          child: Text(label, style: Type.caption.copyWith(color: text)),
        ),
      ),
    );
  }
}
