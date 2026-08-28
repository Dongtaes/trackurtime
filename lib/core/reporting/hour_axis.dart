/// The step, in whole hours, between labels on an hours axis reaching [maxY].
///
/// Whole hours only. A fractional step (fl_chart's default for a short week is
/// 0.5) is drawn by a label that names hours, so 0, 0.5, 1, 1.5 comes out as
/// "0h 0h 1h 1h" — the axis then claims two different heights are the same
/// amount of time, which is worse than a coarser scale.
int hourAxisStep(double maxY, {int maxLabels = 5}) {
  // Steps a reader can divide in their head. Past a day, whole days.
  const steps = [1, 2, 3, 4, 6, 8, 12];
  for (final step in steps) {
    if (maxY ~/ step + 1 <= maxLabels) return step;
  }
  var step = 24;
  while (maxY ~/ step + 1 > maxLabels) {
    step += 24;
  }
  return step;
}
