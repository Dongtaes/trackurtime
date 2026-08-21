import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/platform/instance/duration_syntax.dart';

void main() {
  test('a bare number is minutes, because that is what people mean', () {
    expect(DurationSyntax.tryParse('25'), const Duration(minutes: 25));
  });

  test('reads each unit suffix', () {
    expect(DurationSyntax.tryParse('90s'), const Duration(seconds: 90));
    expect(DurationSyntax.tryParse('25m'), const Duration(minutes: 25));
    expect(DurationSyntax.tryParse('2h'), const Duration(hours: 2));
  });

  test('combines units', () {
    expect(DurationSyntax.tryParse('1h30m'), const Duration(minutes: 90));
    expect(DurationSyntax.tryParse('1h 30m'), const Duration(minutes: 90));
  });

  test('is case insensitive', () {
    expect(DurationSyntax.tryParse('25M'), const Duration(minutes: 25));
  });

  test('rejects nonsense rather than guessing', () {
    for (final input in ['', 'soon', 'm', '-5m', 'abc25m']) {
      expect(DurationSyntax.tryParse(input), isNull, reason: 'input: "$input"');
    }
  });

  test('rejects trailing junk instead of silently ignoring it', () {
    expect(
      DurationSyntax.tryParse('25mx'),
      isNull,
      reason: 'accepting it as 25 minutes would hide a typo in something that '
          'only shows up as wrong data hours later',
    );
  });

  test('zero parses as zero, distinct from unparseable', () {
    expect(DurationSyntax.tryParse('0'), Duration.zero);
    expect(DurationSyntax.tryParse('0s'), Duration.zero);
  });
}
