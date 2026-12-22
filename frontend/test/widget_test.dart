import 'package:flutter_test/flutter_test.dart';
import 'package:cipher_hunt/main.dart';

void main() {
  testWidgets('app builds', (tester) async {
    await tester.pumpWidget(const CipherHuntApp());
  });
}
