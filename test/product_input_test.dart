import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shopping_hero/core/providers/session_provider.dart';
import 'package:shopping_hero/core/providers/shopping_provider.dart';
import 'package:shopping_hero/core/providers/theme_provider.dart';
import 'package:shopping_hero/core/services/auth_service.dart';
import 'package:shopping_hero/core/services/user_repository.dart';
import 'package:shopping_hero/features/shopping_lists/presentation/screens/list_main_page.dart';

class _FakeAuthService extends Fake implements AuthService {}

class _FakeUserRepository extends Fake implements UserRepository {}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    await Hive.openBox('session_box', bytes: Uint8List(0));
  });

  testWidgets('dismissing the input clears it and "+" still adds', (tester) async {
    final theme = ThemeProvider();
    final session = SessionProvider(authService: _FakeAuthService(), userRepository: _FakeUserRepository());
    final shopping = ShoppingProvider(userRepository: _FakeUserRepository());
    shopping.createList(name: 'Compra');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          ChangeNotifierProvider<SessionProvider>.value(value: session),
          ChangeNotifierProvider<ShoppingProvider>.value(value: shopping),
        ],
        child: const MaterialApp(home: ListMainPage(listName: 'Compra')),
      ),
    );
    final field = find.byType(TextFormField);
    String text() => tester.widget<TextFormField>(field).controller!.text;

    await tester.enterText(field, 'Leche');
    await tester.pump();
    await tester.tapAt(const Offset(10, 100));
    await tester.pumpAndSettle();
    expect(text(), isEmpty);

    await tester.enterText(field, 'Pan');
    await tester.pump();
    await tester.tap(find.text('+'));
    await tester.pumpAndSettle();
    expect(shopping.activeProductsForList('Compra').single.name, 'Pan');
    expect(text(), isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    shopping.dispose();
    session.dispose();
    theme.dispose();
  });
}
