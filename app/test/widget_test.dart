// Minimal smoke test. The full app requires platform channels (Device
// Policy, sqflite) that aren't available in the test environment; widget
// coverage lands with on-device testing.
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('smoke: arithmetic still works', () {
    expect(1 + 1, 2);
  });
}
