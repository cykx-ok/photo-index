import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/main.dart';
void main() {
  testWidgets('renders', (t) async {
    await t.pumpWidget(const PhotoIndexApp());
    expect(find.text('开始盘点'), findsOneWidget);
  });
}
