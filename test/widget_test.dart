import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_reproductor_mp3/main.dart';

void main() {
  testWidgets('Carga inicial del Reproductor', (WidgetTester tester) async {
    // Construir la app
    await tester.pumpWidget(const ReproductorApp());

    // Verificar que el título aparece
    expect(find.text('Aura Music Player'), findsOneWidget);

    // Verificar que muestra el mensaje inicial
    expect(find.text('Selecciona una carpeta con música'), findsOneWidget);
  });
}
