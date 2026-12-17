/// The groups a figure can light up.
///
/// Primary is the muscle the movement is for. Secondary assists. The figure
/// picks the front or the back from whichever side holds the primary work.
enum Muscle {
  chest,
  shoulders,
  biceps,
  triceps,
  forearms,
  back,
  lats,
  abs,
  obliques,
  glutes,
  quads,
  hamstrings,
  calves;

  static Muscle? tryParse(String raw) {
    for (final muscle in values) {
      if (muscle.name == raw) return muscle;
    }
    return null;
  }

  String get label => switch (this) {
        chest => 'Chest',
        shoulders => 'Shoulders',
        biceps => 'Biceps',
        triceps => 'Triceps',
        forearms => 'Forearms',
        back => 'Back',
        lats => 'Lats',
        abs => 'Abs',
        obliques => 'Obliques',
        glutes => 'Glutes',
        quads => 'Quads',
        hamstrings => 'Hamstrings',
        calves => 'Calves',
      };

  bool get posterior => switch (this) {
        back || lats || triceps || glutes || hamstrings => true,
        _ => false,
      };
}

List<Muscle> parseMuscles(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  return [
    for (final part in raw.split(','))
      if (Muscle.tryParse(part.trim()) != null) Muscle.tryParse(part.trim())!,
  ];
}

String writeMuscles(List<Muscle> muscles) =>
    muscles.map((m) => m.name).join(',');

/// Front when the primary work is on the front of the body.
bool figureFacesBack(List<Muscle> primary) {
  if (primary.isEmpty) return false;
  final back = primary.where((m) => m.posterior).length;
  return back > primary.length - back;
}
