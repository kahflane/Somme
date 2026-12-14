import 'package:flutter_test/flutter_test.dart';
import 'package:somme/theme/tokens.dart';

void main() {
  test('springs start quick, settle at 1, and the snappy one goes a little past', () {
    expect(Motion.smooth.transform(1), 1);
    expect(Motion.smooth.transform(.1), greaterThan(.1));
    expect(Motion.smooth.transform(.99), closeTo(1, .01));
    var most = 0.0;
    for (var t = 0.0; t <= 1; t += .01) {
      final v = Motion.smooth.transform(t);
      expect(v, inInclusiveRange(0, 1));
      most = Motion.snappy.transform(t) > most ? Motion.snappy.transform(t) : most;
    }
    expect(most, greaterThan(1));
    expect(most, lessThan(1.1));
  });
}
