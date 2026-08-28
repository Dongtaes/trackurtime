import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/reporting/hour_axis.dart';

void main() {
  group('hourAxisStep', () {
    test('a short week is labelled every whole hour', () {
      expect(hourAxisStep(2), 1);
      expect(hourAxisStep(4), 1);
    });

    test('never returns a fraction, so two ticks cannot share a label', () {
      // 0, 0.5, 1, 1.5 rendered as whole hours reads "0h 0h 1h 1h", which is
      // the axis claiming two different heights are the same time.
      for (var maxY = 1.0; maxY <= 40; maxY += 0.5) {
        final step = hourAxisStep(maxY);
        expect(step, greaterThanOrEqualTo(1));
        expect(step, isA<int>());
      }
    });

    test('a long day thins the labels instead of stacking them', () {
      expect(hourAxisStep(10), 3);
      expect(hourAxisStep(16), 4);
      expect(hourAxisStep(24), 6);
    });

    test('labels stay within the requested count', () {
      for (var maxY = 1.0; maxY <= 200; maxY += 0.5) {
        final step = hourAxisStep(maxY);
        expect(
          maxY ~/ step + 1,
          lessThanOrEqualTo(5),
          reason: 'maxY $maxY with step $step overfills the axis',
        );
      }
    });
  });
}
