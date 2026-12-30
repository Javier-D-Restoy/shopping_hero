import 'dart:async';
import 'dart:io';
import 'package:shopping_hero/features/products/presentation/widgets/animated_product_grid.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shopping_hero/core/models/product_model.dart';
import 'package:shopping_hero/core/providers/session_provider.dart';
import 'package:shopping_hero/core/providers/shopping_provider.dart';
import 'package:shopping_hero/core/providers/theme_provider.dart';
import 'package:shopping_hero/core/services/auth_service.dart';
import 'package:shopping_hero/core/services/user_repository.dart';
import 'package:shopping_hero/features/products/presentation/widgets/product_bubble.dart';
import 'package:shopping_hero/features/shopping_lists/presentation/screens/list_main_page.dart';

class _FakeFirestore extends Fake implements FirebaseFirestore {}

class _FakeAuthService extends Fake implements AuthService {}

class FakeUserRepository extends UserRepository {
  FakeUserRepository() : super(firestore: _FakeFirestore());

  final List<String> emails = [];
  bool failSharedDelete = false;
  Map<String, Map<String, List<Product>>>? savedLists;

  @override
  Future<void> saveShoppingLists({
    required String uid,
    required Map<String, Map<String, List<Product>>> shoppingLists,
    Map<String, List<String>>? listCategories,
    Map<String, DateTime>? listUpdatedAt,
    Map<String, String>? listIds,
    Map<String, String>? canonicalListNames,
    Map<String, DateTime>? listCreatedAt,
    Map<String, DateTime>? deletedLists,
  }) async {
    savedLists = shoppingLists;
  }

  @override
  Future<String> shareShoppingList({
    required String ownerUid,
    required String listName,
    required String recipientEmail,
    required List<Product> activeProducts,
    required List<Product> frequentProducts,
    required List<String> categories,
    required DateTime localUpdatedAt,
    String? preferredListId,
  }) async {
    emails.add(recipientEmail);
    return 'shared-$listName-${emails.length}';
  }

  @override
  Future<void> deleteSharedShoppingList(String listId) async {
    if (failSharedDelete) throw Exception('Firestore no disponible');
  }
}

class _SlowSaveRepository extends FakeUserRepository {
  final gate = Completer<void>();
  int saves = 0;

  @override
  Future<void> saveShoppingLists({
    required String uid,
    required Map<String, Map<String, List<Product>>> shoppingLists,
    Map<String, List<String>>? listCategories,
    Map<String, DateTime>? listUpdatedAt,
    Map<String, String>? listIds,
    Map<String, String>? canonicalListNames,
    Map<String, DateTime>? listCreatedAt,
    Map<String, DateTime>? deletedLists,
  }) async {
    if (++saves == 1) await gate.future;
  }
}

class _OlderCloudRepository extends FakeUserRepository {
  _OlderCloudRepository(this.listId);

  final String listId;

  @override
  Future<Map<String, Map<String, dynamic>>> getShoppingListsWithCategories(String uid) async => {
    'Compra': {
      'active': [Product(id: 'pan', name: 'Pan', price: 1, lastAdded: DateTime(2020))],
      'frequent': <Product>[],
      'categories': <String>['Genérico'],
      'createdAt': DateTime(2020),
    },
  };

  @override
  Future<Map<String, DateTime>> getShoppingListTimestamps(String uid) async => {'Compra': DateTime(2020)};

  @override
  Future<Map<String, String>> getShoppingListIds(String uid) async => {'Compra': listId};

  @override
  Future<Map<String, DateTime>> getDeletedShoppingListTimestamps(String uid) async => {};

  @override
  Future<Map<String, Map<String, dynamic>>> getSharedShoppingLists(String uid) async => {};
}

class _FailingCloudRepository extends FakeUserRepository {
  @override
  Future<Map<String, Map<String, dynamic>>> getShoppingListsWithCategories(String uid) async {
    throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
  }
}

class _LegacyCopyRepository extends UserRepository {
  _LegacyCopyRepository(
    this.product, {
    this.sharedOwnerUid = 'owner-1',
    Product? sharedProduct,
    this.personalListName = 'Lista 6 (2)',
    List<Product>? personalProducts,
  }) : _sharedProduct = sharedProduct ?? product,
       _personalProducts = personalProducts ?? [product],
       super(firestore: _FakeFirestore());

  final Product product;
  final String sharedOwnerUid;
  final Product _sharedProduct;
  final String personalListName;
  final List<Product> _personalProducts;
  Map<String, Map<String, List<Product>>>? savedPersonalLists;
  List<Product>? savedSharedActive;

  @override
  Future<Map<String, Map<String, dynamic>>> getShoppingListsWithCategories(String uid) async => {
    personalListName: {
      'active': _personalProducts,
      'frequent': <Product>[],
      'categories': <String>['Genérico'],
      'createdAt': DateTime(2025, 1, 1),
    },
  };

  @override
  Future<Map<String, DateTime>> getShoppingListTimestamps(String uid) async => {personalListName: DateTime(2025, 1, 2)};

  @override
  Future<Map<String, String>> getShoppingListIds(String uid) async => {personalListName: 'legacy-personal-id'};

  @override
  Future<Map<String, DateTime>> getDeletedShoppingListTimestamps(String uid) async => {};

  @override
  Future<Map<String, Map<String, dynamic>>> getSharedShoppingLists(String uid) async => {
    'shared-list-id': {
      'listId': 'shared-list-id',
      'ownerUid': sharedOwnerUid,
      'name': 'Lista 6',
      'memberUids': [uid],
      'active': [_sharedProduct.toMap()],
      'frequent': <Map<String, dynamic>>[],
      'categories': <String>['Genérico'],
      'updatedAt': Timestamp.fromDate(DateTime(2025, 1, 2)),
    },
  };

  @override
  Future<Map<String, DateTime>> getAcceptedShareInvitationTimestamps(String uid) async => {
    'shared-list-id': DateTime(2025, 1, 2),
  };

  @override
  Future<void> saveShoppingLists({
    required String uid,
    required Map<String, Map<String, List<Product>>> shoppingLists,
    Map<String, List<String>>? listCategories,
    Map<String, DateTime>? listUpdatedAt,
    Map<String, String>? listIds,
    Map<String, String>? canonicalListNames,
    Map<String, DateTime>? listCreatedAt,
    Map<String, DateTime>? deletedLists,
  }) async {
    savedPersonalLists = shoppingLists;
  }

  @override
  Future<void> saveSharedShoppingList({
    required String listId,
    required String name,
    required List<Product> active,
    required List<Product> frequent,
    required DateTime updatedAt,
    List<String>? categories,
    Map<String, DateTime>? deletedProductTimestamps,
  }) async {
    savedSharedActive = active;
  }
}

void main() {
  setUpAll(() {
    final tempDir = Directory.systemTemp.createTempSync('hive_test');
    Hive.init(tempDir.path);
  });
  test('restored online sessions require the same Firebase user', () async {
    for (final firebaseUid in <String?>['user-1', null, 'other-user']) {
      final box = await Hive.openBox('session_box');
      await box.clear();
      await box.putAll({
        'uid': 'user-1',
        'email': 'user@example.com',
        'displayName': 'Usuario',
        'isOffline': false,
        'isLoggedIn': true,
        'hasActiveSession': true,
        'lastRoute': 'listManager',
      });
      await box.close();
      final session = SessionProvider(authService: _FakeAuthService(), userRepository: FakeUserRepository());
      await session.init();
      await session.reconcileFirebaseSession(firebaseUid);

      expect(session.hasActiveSession, firebaseUid == 'user-1');
      expect(session.isLoggedIn, firebaseUid == 'user-1');
      expect(session.uid, firebaseUid == 'user-1' ? 'user-1' : null);
      if (firebaseUid != 'user-1') {
        expect(session.lastRoute, 'login');
        expect(Hive.box('session_box').get('hasActiveSession'), isFalse);
      }
      session.dispose();
      await Hive.box('session_box').close();
    }
  });

  test('restored offline sessions do not require a Firebase user', () async {
    final box = await Hive.openBox('session_box');
    await box.clear();
    await box.putAll({'isOffline': true, 'isLoggedIn': false, 'hasActiveSession': true});
    await box.close();
    final session = SessionProvider(authService: _FakeAuthService(), userRepository: FakeUserRepository());
    await session.init();
    await session.reconcileFirebaseSession(null);
    expect(session.hasActiveSession, isTrue);
    expect(session.isOffline, isTrue);
    session.dispose();
    await Hive.box('session_box').close();
  });

  test('failed cloud refresh preserves the restored online cache', () async {
    const boxName = 'shopping_lists_online_cache';
    final box = Hive.isBoxOpen(boxName) ? Hive.box(boxName) : await Hive.openBox(boxName);
    await box.clear();
    await box.put('shopping_lists', {
      'Compra': {
        'active': [Product(id: 'pan', name: 'Pan', lastAdded: DateTime(2024)).toMapHive()],
        'frequent': <Map<String, dynamic>>[],
      },
    });
    final shopping = ShoppingProvider(userRepository: _FailingCloudRepository());
    await shopping.setCurrentUser('user-1', isOffline: false);
    await shopping.init(isOffline: false);
    await shopping.refreshFromCloud();
    expect(shopping.syncStatus, ShoppingSyncStatus.error);
    expect(shopping.syncErrorCode, 'permission-denied');
    expect(shopping.activeProductsForList('Compra').single.id, 'pan');
    expect((box.get('shopping_lists') as Map).containsKey('Compra'), isTrue);
    await shopping.clearCurrentUser();
    shopping.dispose();
    await box.clear();
  });

  test('restored local edits win over an older cloud list', () async {
    const boxName = 'shopping_lists_online_cache';
    final box = Hive.isBoxOpen(boxName) ? Hive.box(boxName) : await Hive.openBox(boxName);
    await box.clear();
    final first = ShoppingProvider(userRepository: FakeUserRepository());
    await first.setCurrentUser('user-1', isOffline: false);
    await first.init(isOffline: false);
    first.createList(name: 'Compra');
    first.shoppingLists['Compra']!['active']!.add(Product(id: 'pan', name: 'Pan', price: 5, lastAdded: DateTime(2020)));
    await first.saveToStorage(mergeCloud: false);
    final listId = (box.get('shopping_list_ids') as Map)['Compra'] as String;
    expect((box.get('list_updated_at') as Map)['Compra'], isA<int>());
    await first.clearCurrentUser();
    first.dispose();

    final repository = _OlderCloudRepository(listId);
    final restored = ShoppingProvider(userRepository: repository);
    await restored.setCurrentUser('user-1', isOffline: false);
    await restored.init(isOffline: false);
    await restored.refreshFromCloud();
    expect(restored.syncStatus, ShoppingSyncStatus.synced);
    expect(restored.activeProductsForList('Compra').single.price, 5);
    expect(repository.savedLists!['Compra']!['active']!.single.price, 5);
    await restored.clearCurrentUser();
    restored.dispose();
    await box.clear();
  });

  testWidgets('grid slides moved items and paints earlier positions on top', (tester) async {
    Widget grid(List<String> ids) => MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 300,
          child: AnimatedProductGrid(spacing: 0, children: [for (final id in ids) SizedBox(key: ValueKey(id))]),
        ),
      ),
    );
    double left(String id) => tester.getTopLeft(find.byKey(ValueKey(id)).last).dx;

    await tester.pumpWidget(grid(['a', 'b']));
    await tester.pumpWidget(grid(['b', 'a']));
    await tester.pump(const Duration(milliseconds: 150));
    expect(left('a'), inExclusiveRange(0, 100));
    expect(left('b'), inExclusiveRange(0, 100));
    final stack = tester.widget<Stack>(
      find.descendant(of: find.byType(AnimatedProductGrid), matching: find.byType(Stack)),
    );
    expect(stack.children.last.key, const ValueKey('b'));
    await tester.pumpAndSettle();
    expect(left('a'), 100);
    expect(left('b'), 0);
  });

  testWidgets('entry fade blinks twice and survives a rebuild', (tester) async {
    final theme = ThemeProvider();
    Widget bubble(bool animate) => ChangeNotifierProvider<ThemeProvider>.value(
      value: theme,
      child: MaterialApp(
        home: ProductBubble(label: 'Pan', amount: 1, productAdd: ProductAdd.active, animateOnEntry: animate),
      ),
    );
    double opacity() => tester
        .widget<FadeTransition>(
          find.descendant(of: find.byType(ProductBubble), matching: find.byType(FadeTransition)).first,
        )
        .opacity
        .value;

    await tester.pumpWidget(bubble(true));
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 166));
    await tester.pumpWidget(bubble(false));
    expect(opacity(), closeTo(1, 0.05));
    await tester.pump(const Duration(milliseconds: 167));
    expect(opacity(), closeTo(0, 0.05));
    await tester.pumpAndSettle();
    expect(opacity(), 1);
    theme.dispose();
  });

  testWidgets('removal blocks the product and deletes it after the fade', (tester) async {
    final shopping = ShoppingProvider(userRepository: FakeUserRepository());
    shopping.createList(name: 'Compra');
    shopping.addActiveProductToList('Compra', 'Pan');
    final id = shopping.activeProductsForList('Compra').single.id;
    final editorClosed = Completer<void>();

    final removal = shopping.removeProductAnimated(
      'Compra',
      id,
      editorClosed: editorClosed.future,
      fade: ProductBubble.fadeDuration,
    );
    expect(shopping.isRemovingProduct(id), isTrue);
    expect(shopping.isFadingProduct(id), isFalse);
    shopping.moveActiveProductToFrequent('Compra', id);
    expect(shopping.activeProductsForList('Compra').single.id, id);

    editorClosed.complete();
    await tester.pump();
    expect(shopping.isFadingProduct(id), isTrue);
    await tester.pump(ProductBubble.fadeDuration);
    await removal;
    expect(shopping.activeProductsForList('Compra'), isEmpty);
    expect(shopping.isRemovingProduct(id), isFalse);
    shopping.dispose();
  });

  testWidgets('product search filters and moves products', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final shopping = ShoppingProvider(userRepository: FakeUserRepository());
    shopping.createList(name: 'Compra');
    shopping.shoppingLists['Compra']!['active']!.addAll([
      Product(id: 'chocolate', name: 'Chocolate', lastAdded: DateTime(2024)),
      Product(id: 'leche', name: 'Leche', lastAdded: DateTime(2024)),
      for (var index = 0; index < 12; index++) Product(id: 'z$index', name: 'Z$index', lastAdded: DateTime(2024)),
    ]);
    shopping.shoppingLists['Compra']!['frequent']!.add(Product(id: 'carne', name: 'Carne', lastAdded: DateTime(2024)));
    final theme = ThemeProvider();
    final focus = FocusNode();
    final controller = TextEditingController();
    Product? edited;
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ProductSearchPanel(
                  listName: 'Compra',
                  focusNode: focus,
                  controller: controller,
                  shoppingProvider: shopping,
                  themeProvider: theme,
                  onEdit: (product) => edited = product,
                ),
                TextFormField(focusNode: focus, controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byType(ProductBubble), findsNothing);
    await tester.tap(find.byType(TextFormField));
    await tester.pump();
    expect(find.byType(ProductBubble), findsNothing);
    expect(
      find.descendant(of: find.byType(ProductSearchPanel), matching: find.byType(TextFieldTapRegion)),
      findsNothing,
    );
    await tester.enterText(find.byType(TextFormField), '   ');
    await tester.pump();
    expect(
      find.descendant(of: find.byType(ProductSearchPanel), matching: find.byType(TextFieldTapRegion)),
      findsNothing,
    );
    await tester.enterText(find.byType(TextFormField), ' C ');
    await tester.pump();
    expect(find.byType(ProductBubble), findsNWidgets(3));
    expect(find.byKey(const ValueKey('search-leche-active')), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), ' RN ');
    await tester.pump();
    expect(find.byKey(const ValueKey('search-carne-frequent')), findsOneWidget);
    expect(find.byType(ProductBubble), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), ' C ');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('search-carne-frequent')));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    expect(find.byKey(const ValueKey('search-carne-active')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-chocolate-active')));
    await tester.pump();
    expect(find.byKey(const ValueKey('search-chocolate-frequent')), findsOneWidget);
    await tester.longPress(find.byKey(const ValueKey('search-carne-active')));
    await tester.pump();
    expect(edited?.id, 'carne');
    await tester.enterText(find.byType(TextFormField), 'LATE');
    await tester.pump();
    expect(find.byKey(const ValueKey('search-chocolate-frequent')), findsOneWidget);
    expect(find.byType(ProductBubble), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'xyz');
    await tester.pump();
    expect(find.text('Sin resultados'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'z');
    await tester.pump();
    tester.view.physicalSize = const Size(900, 640);
    await tester.pump();
    final grid = tester.widget<GridView>(
      find.descendant(of: find.byType(ProductSearchPanel), matching: find.byType(GridView)),
    );
    expect((grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount).crossAxisCount, 3);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('search-z11-active')),
      120,
      scrollable: find.descendant(of: find.byType(ProductSearchPanel), matching: find.byType(Scrollable)),
    );
    expect(find.byKey(const ValueKey('search-z11-active')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextFormField), '');
    await tester.pump();
    expect(find.byType(ProductBubble), findsNothing);
    expect(
      find.descendant(of: find.byType(ProductSearchPanel), matching: find.byType(TextFieldTapRegion)),
      findsNothing,
    );

    expect(shopping.activeProductsForList('Compra').map((product) => product.id), contains('carne'));
    expect(shopping.frequentProductsForList('Compra').map((product) => product.id), contains('chocolate'));
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    controller.dispose();
    theme.dispose();
    shopping.dispose();
  });

  testWidgets('search panel fits result rows up to its maximum height', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final shopping = ShoppingProvider(userRepository: FakeUserRepository());
    shopping.createList(name: 'Compra');
    shopping.shoppingLists['Compra']!['active']!.addAll([
      for (final name in ['abc1', 'abc2', 'abc3', 'abd', 'ae', 'af', 'ag'])
        Product(id: name, name: name, lastAdded: DateTime(2024)),
    ]);
    final theme = ThemeProvider();
    final focus = FocusNode();
    final controller = TextEditingController();
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ProductSearchPanel(
                  listName: 'Compra',
                  focusNode: focus,
                  controller: controller,
                  shoppingProvider: shopping,
                  themeProvider: theme,
                  onEdit: (_) {},
                ),
                TextFormField(focusNode: focus, controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    final field = find.byType(TextFormField);
    final panelRegion = find.descendant(of: find.byType(ProductSearchPanel), matching: find.byType(TextFieldTapRegion));
    await tester.tap(field);
    await tester.enterText(field, 'abc1');
    await tester.pump();
    final oneRowHeight = tester.getSize(panelRegion).height;
    expect(oneRowHeight, lessThan(260));
    final narrowBubble = tester.getSize(find.byKey(const ValueKey('search-abc1-active')));
    expect(narrowBubble.width, closeTo(narrowBubble.height, 0.01));
    await tester.enterText(field, 'abc');
    await tester.pump();
    expect(tester.getSize(panelRegion).height, oneRowHeight);
    await tester.enterText(field, 'ab');
    await tester.pump();
    final twoRowHeight = tester.getSize(panelRegion).height;
    expect(twoRowHeight, greaterThan(oneRowHeight));
    expect(twoRowHeight, lessThan(260));
    final grid = find.descendant(of: find.byType(ProductSearchPanel), matching: find.byType(Scrollable));
    expect(tester.state<ScrollableState>(grid).position.maxScrollExtent, 0);
    expect(
      tester.getRect(find.byKey(const ValueKey('search-abd-active'))).bottom,
      lessThanOrEqualTo(tester.getRect(panelRegion).bottom),
    );
    await tester.enterText(field, 'a');
    await tester.pump();
    expect(tester.getSize(panelRegion).height, 260);
    expect(tester.state<ScrollableState>(grid).position.maxScrollExtent, greaterThan(0));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('search-ag-active')), 120, scrollable: grid);
    expect(find.byKey(const ValueKey('search-ag-active')), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 500);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(tester.getSize(panelRegion).height, lessThan(260));
    expect(tester.state<ScrollableState>(grid).position.maxScrollExtent, greaterThan(0));
    tester.view.resetViewInsets();
    await tester.pump();
    tester.view.physicalSize = const Size(900, 800);
    await tester.enterText(field, 'abc1');
    await tester.pump();
    final wideBubble = tester.getSize(find.byKey(const ValueKey('search-abc1-active')));
    expect(wideBubble.width, greaterThan(narrowBubble.width));
    expect(wideBubble.width, closeTo(wideBubble.height, 0.01));
    expect(tester.getSize(panelRegion).height, 260);
    expect(tester.state<ScrollableState>(grid).position.maxScrollExtent, greaterThan(0));
    await tester.enterText(field, 'xyz');
    await tester.pump();
    expect(find.text('Sin resultados'), findsOneWidget);
    expect(tester.getSize(panelRegion).height, lessThan(oneRowHeight));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    controller.dispose();
    theme.dispose();
    shopping.dispose();
  });

  testWidgets('search focus blocks and dims the list until an outside tap', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final shopping = ShoppingProvider(userRepository: FakeUserRepository());
    shopping.createList(name: 'Compra');
    shopping.shoppingLists['Compra']!['active']!.add(Product(id: 'pan', name: 'Pan', lastAdded: DateTime(2024)));
    final theme = ThemeProvider();
    final focus = FocusNode();
    final controller = TextEditingController();
    var edits = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            extendBody: true,
            resizeToAvoidBottomInset: false,
            body: Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(key: ValueKey('list-background'), color: Colors.blue),
                ),
                Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: SizedBox(
                      width: 110,
                      height: 110,
                      child: ProductBubble(
                        key: const ValueKey('list-pan'),
                        label: 'Pan',
                        amount: 1,
                        productAdd: ProductAdd.active,
                        onTap: () => shopping.moveActiveProductToFrequent('Compra', 'pan'),
                        onLongPress: () => edits++,
                      ),
                    ),
                  ),
                ),
                ProductSearchDismissBarrier(focusNode: focus),
              ],
            ),
            bottomNavigationBar: Builder(
              builder: (context) => Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ProductSearchPanel(
                      listName: 'Compra',
                      focusNode: focus,
                      controller: controller,
                      shoppingProvider: shopping,
                      themeProvider: theme,
                      onEdit: (_) {},
                    ),
                    Container(
                      key: const ValueKey('entry-form'),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                      ),
                      child: TextFormField(
                        focusNode: focus,
                        controller: controller,
                        onTapOutside: (_) => focus.unfocus(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final form = find.byKey(const ValueKey('entry-form'));
    final background = find.byKey(const ValueKey('list-background'));
    final inactiveCorner = tester.getTopLeft(form) + const Offset(2, 2);
    expect(tester.getRect(background).contains(inactiveCorner), isTrue);

    await tester.tap(find.byType(TextFormField));
    await tester.pump();
    await tester.enterText(find.byType(TextFormField), 'pa');
    await tester.pump();
    final listBarrier = find.descendant(
      of: find.byType(ProductSearchDismissBarrier),
      matching: find.byType(ModalBarrier),
    );
    expect(listBarrier, findsOneWidget);
    expect(tester.widget<ModalBarrier>(listBarrier).color!.a, greaterThan(0));
    final panel = find.byType(ProductSearchPanel);
    final panelContainer = tester.widget<Container>(find.descendant(of: panel, matching: find.byType(Container)).first);
    expect((panelContainer.decoration! as BoxDecoration).border!.top.width, greaterThan(0));
    final panelRect = tester.getRect(find.descendant(of: panel, matching: find.byType(Container)).first);
    final formRect = tester.getRect(form);
    expect(panelRect.bottom, greaterThan(formRect.top));
    expect(panelRect.contains(formRect.topLeft + const Offset(2, 2)), isTrue);
    final corner = panelRect.topLeft + const Offset(2, 2);
    expect(tester.getRect(listBarrier).contains(corner), isTrue);
    await tester.tapAt(corner);
    await tester.pump();
    expect(focus.hasFocus, isFalse);

    await tester.tap(find.byType(TextFormField));
    await tester.pump();

    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('list-pan'))));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    expect(listBarrier, findsNothing);
    expect(shopping.activeProductsForList('Compra').single.id, 'pan');
    expect(shopping.frequentProductsForList('Compra'), isEmpty);

    await tester.tap(find.byType(TextFormField));
    await tester.pump();
    await tester.longPressAt(tester.getCenter(find.byKey(const ValueKey('list-pan'))));
    await tester.pump();
    expect(edits, 0);
    expect(shopping.activeProductsForList('Compra').single.id, 'pan');
    await tester.tap(find.byKey(const ValueKey('list-pan')));
    await tester.pump();
    expect(shopping.frequentProductsForList('Compra').single.id, 'pan');

    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    controller.dispose();
    theme.dispose();
    shopping.dispose();
  });

  testWidgets('back closes search before leaving and keyboard dismissal clears focus', (tester) async {
    final focus = FocusNode();
    final controller = TextEditingController();
    var leaves = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ProductSearchBackHandler(
          focusNode: focus,
          onLeave: () => leaves++,
          child: Scaffold(
            body: TextField(focusNode: focus, controller: controller),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    expect(leaves, 0);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(leaves, 1);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    expect(leaves, 1);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    controller.dispose();
  });

  test('product moves persist in Hive', () async {
    final box = Hive.isBoxOpen('shopping_lists_guest')
        ? Hive.box('shopping_lists_guest')
        : await Hive.openBox('shopping_lists_guest');
    await box.clear();
    final shopping = ShoppingProvider(userRepository: FakeUserRepository());
    await shopping.init();
    shopping.createList(name: 'Compra');
    shopping.shoppingLists['Compra']!['active']!.add(
      Product(id: 'chocolate', name: 'Chocolate', lastAdded: DateTime(2024)),
    );
    shopping.shoppingLists['Compra']!['frequent']!.add(Product(id: 'carne', name: 'Carne', lastAdded: DateTime(2024)));
    shopping.moveActiveProductToFrequent('Compra', 'chocolate');
    shopping.moveFrequentProductToActive('Compra', 'carne');
    await shopping.saveToStorage(mergeCloud: false);
    final stored = box.get('shopping_lists') as Map;
    final storedList = stored['Compra'] as Map;
    expect((storedList['active'] as List).map((product) => product['id']), contains('carne'));
    expect((storedList['frequent'] as List).map((product) => product['id']), contains('chocolate'));
    shopping.dispose();
    await box.clear();
  });

  test('a save waits for the one running in the background', () async {
    final repository = _SlowSaveRepository();
    final shopping = ShoppingProvider(userRepository: repository);
    await shopping.init(isOffline: false);
    await shopping.setCurrentUser('user', isOffline: false);

    final background = shopping.saveToStorage(mergeCloud: false);
    final next = shopping.saveToStorage(mergeCloud: false);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(repository.saves, 1);

    repository.gate.complete();
    await Future.wait([background, next]);
    expect(repository.saves, 2);
    await shopping.clearCurrentUser();
    shopping.dispose();
  });

  test('product moves are included in the Firestore save', () async {
    final box = Hive.isBoxOpen('shopping_lists_online_cache')
        ? Hive.box('shopping_lists_online_cache')
        : await Hive.openBox('shopping_lists_online_cache');
    await box.clear();
    final repository = FakeUserRepository();
    final shopping = ShoppingProvider(userRepository: repository);
    await shopping.init(isOffline: false);
    await shopping.setCurrentUser('user', isOffline: false);
    shopping.createList(name: 'Compra');
    shopping.shoppingLists['Compra']!['active']!.add(
      Product(id: 'chocolate', name: 'Chocolate', lastAdded: DateTime(2024)),
    );
    shopping.shoppingLists['Compra']!['frequent']!.add(Product(id: 'carne', name: 'Carne', lastAdded: DateTime(2024)));
    shopping.moveActiveProductToFrequent('Compra', 'chocolate');
    shopping.moveFrequentProductToActive('Compra', 'carne');
    await shopping.saveToStorage(mergeCloud: false);

    expect(repository.savedLists!['Compra']!['active']!.map((product) => product.id), contains('carne'));
    expect(repository.savedLists!['Compra']!['frequent']!.map((product) => product.id), contains('chocolate'));
    expect(shopping.syncStatus, ShoppingSyncStatus.synced);
    await shopping.clearCurrentUser();
    shopping.dispose();
    await box.clear();
  });

  test('renaming a list preserves its original position', () {
    final provider = ShoppingProvider(userRepository: FakeUserRepository());
    provider.createList(name: 'Mercadona');
    provider.createList(name: 'Aldi');
    provider.createList(name: 'Abuela');

    final before = provider.shoppingLists.keys.toList();
    expect(before, ['Mercadona', 'Aldi', 'Abuela']);

    provider.renameList('Aldi', 'Aldi Renombrada');

    final after = provider.shoppingLists.keys.toList();
    expect(after, ['Mercadona', 'Aldi Renombrada', 'Abuela']);
    expect(provider.orderedListNames, after);
  });

  test('shared list aliases avoid name collisions and remain unique', () {
    expect(ShoppingProvider.sharedListDisplayName('Lista 6', ['Lista 6']), 'Lista 6 (compartida)');
    expect(
      ShoppingProvider.sharedListDisplayName('Lista 6', ['Lista 6', 'Lista 6 (compartida)']),
      'Lista 6 (compartida 2)',
    );
  });

  test('new lists append after the manually ordered lists', () {
    final provider = ShoppingProvider(userRepository: FakeUserRepository());
    provider.createList(name: 'Lista A');
    provider.createList(name: 'Lista B');
    provider.createList(name: 'Lista C');

    provider.reorderLists(0, 2);
    expect(provider.orderedListNames, ['Lista B', 'Lista C', 'Lista A']);

    provider.createList(name: 'Lista D');
    expect(provider.orderedListNames, ['Lista B', 'Lista C', 'Lista A', 'Lista D']);
  });

  test('custom category colors follow renames, deletions and ignore Genérico', () {
    final provider = ShoppingProvider(userRepository: FakeUserRepository());
    provider.createList(name: 'Mercadona');
    provider.addCategoryToList('Mercadona', 'Lacteos');

    provider.setCategoryColor('Mercadona', 'Lacteos', Colors.teal);
    provider.setCategoryColor('Mercadona', 'Genérico', Colors.red);

    expect(provider.customCategoryColor('Mercadona', 'Lacteos')?.toARGB32(), Colors.teal.toARGB32());
    expect(provider.customCategoryColor('Mercadona', 'Genérico'), isNull);
    expect(ThemeProvider().getCategoryColor('Genérico', ['Lacteos', 'Genérico']), Colors.blueGrey);

    provider.renameCategoryInList('Mercadona', 'Lacteos', 'Refrigerados');
    expect(provider.customCategoryColor('Mercadona', 'Lacteos'), isNull);
    expect(provider.customCategoryColor('Mercadona', 'Refrigerados')?.toARGB32(), Colors.teal.toARGB32());

    provider.removeCategoryFromList('Mercadona', 'Refrigerados');
    expect(provider.customCategoryColor('Mercadona', 'Refrigerados'), isNull);
  });

  test('renaming a category updates its products and rejects duplicates', () {
    final provider = ShoppingProvider(userRepository: FakeUserRepository());
    provider.createList(name: 'Mercadona');
    provider.addCategoryToList('Mercadona', 'Lacteos');
    provider.addCategoryToList('Mercadona', 'Fruta');
    provider.addActiveProductToList('Mercadona', 'Leche');
    final id = provider.activeProductsForList('Mercadona').single.id;
    provider.updateProduct('Mercadona', id, name: 'Leche', frequency: 1, amount: 1, category: 'Lacteos');

    expect(provider.renameCategoryInList('Mercadona', 'Lacteos', 'fruta'), isFalse);
    expect(provider.renameCategoryInList('Mercadona', 'Lacteos', 'Lacteos'), isTrue);
    expect(provider.renameCategoryInList('Mercadona', 'Lacteos', 'Refrigerados'), isTrue);

    final categories = provider.categoriesForList('Mercadona');
    expect(categories, ['Refrigerados', 'Fruta', 'Genérico']);
    expect(provider.activeProductsForList('Mercadona').single.category, 'Refrigerados');
  });

  test('reordering the first list to the second position moves it down', () {
    final provider = ShoppingProvider(userRepository: FakeUserRepository());
    provider.createList(name: 'Mercadona');
    provider.createList(name: 'Prueba');

    provider.reorderLists(0, 1);

    expect(provider.orderedListNames, ['Prueba', 'Mercadona']);
  });

  test('reordering the second list to the first position moves it up', () {
    final provider = ShoppingProvider(userRepository: FakeUserRepository());
    provider.createList(name: 'Mercadona');
    provider.createList(name: 'Prueba');

    provider.reorderLists(1, 0);

    expect(provider.orderedListNames, ['Prueba', 'Mercadona']);
  });

  test('clears the online Hive cache after queued writes finish', () async {
    const onlineBoxName = 'shopping_lists_online_cache';
    final box = Hive.isBoxOpen(onlineBoxName) ? Hive.box(onlineBoxName) : await Hive.openBox(onlineBoxName);
    await box.clear();

    final provider = ShoppingProvider(userRepository: FakeUserRepository());
    await provider.init(isOffline: false);
    provider.createList(name: 'Cambio pendiente');

    await provider.clearLocalShoppingCache();

    expect(box.get('shopping_lists'), isNull);
    expect(provider.shoppingLists, isEmpty);
  });

  test('removes a legacy personal copy when it matches an owned shared list', () async {
    final product = Product(id: 'product-pan', name: 'Pan', lastAdded: DateTime(2025, 1, 1));
    final repository = _LegacyCopyRepository(product);
    final provider = ShoppingProvider(userRepository: repository);
    provider.setCurrentUser('owner-1', isOffline: false);

    const onlineBoxName = 'shopping_lists_online_cache';
    if (Hive.isBoxOpen(onlineBoxName)) {
      await Hive.box(onlineBoxName).clear();
    }

    await provider.saveToStorage();
    await provider.saveToStorage();

    expect(provider.shoppingLists.keys, ['Lista 6']);
    expect(provider.isSharedList('Lista 6'), isTrue);
    expect(repository.savedPersonalLists, isEmpty);
    expect(repository.savedSharedActive, hasLength(1));
  });

  test('preserves a same-named personal list when the shared owner is another user', () async {
    final product = Product(id: 'product-pan', name: 'Pan', lastAdded: DateTime(2025, 1, 1));
    final repository = _LegacyCopyRepository(
      product,
      sharedOwnerUid: 'owner-2',
      sharedProduct: Product(id: 'shared-pan-from-owner-2', name: 'Pan', amount: 2, lastAdded: DateTime(2025, 1, 1)),
    );
    final provider = ShoppingProvider(userRepository: repository);
    provider.setCurrentUser('owner-1', isOffline: false);

    const onlineBoxName = 'shopping_lists_online_cache';
    if (Hive.isBoxOpen(onlineBoxName)) {
      await Hive.box(onlineBoxName).clear();
    }

    await provider.saveToStorage();

    expect(provider.shoppingLists.keys, containsAll(['Lista 6', 'Lista 6 (2)']));
    expect(provider.isSharedList('Lista 6'), isTrue);
    expect(provider.isSharedList('Lista 6 (2)'), isFalse);
    expect(repository.savedPersonalLists, hasLength(1));
  });

  test('removes an exact legacy copy of another owner shared list', () async {
    final product = Product(id: 'product-pan', name: 'Pan', lastAdded: DateTime(2025, 1, 1));
    final repository = _LegacyCopyRepository(
      product,
      sharedOwnerUid: 'owner-2',
      sharedProduct: Product(id: 'shared-product-pan', name: 'Pan', lastAdded: DateTime(2025, 1, 2)),
    );
    final provider = ShoppingProvider(userRepository: repository);
    provider.setCurrentUser('owner-1', isOffline: false);

    const onlineBoxName = 'shopping_lists_online_cache';
    if (Hive.isBoxOpen(onlineBoxName)) {
      await Hive.box(onlineBoxName).clear();
    }

    await provider.saveToStorage();
    await provider.saveToStorage();

    expect(provider.shoppingLists.keys, ['Lista 6']);
    expect(provider.isSharedList('Lista 6'), isTrue);
    expect(repository.savedPersonalLists, isEmpty);
    expect(repository.savedSharedActive, hasLength(1));
  });

  test('removes an empty legacy generated shared alias', () async {
    final sharedProduct = Product(id: 'shared-pan', name: 'Pan', lastAdded: DateTime(2025, 1, 1));
    final repository = _LegacyCopyRepository(
      sharedProduct,
      sharedOwnerUid: 'owner-2',
      personalListName: 'Lista 6 (compartida) (2)',
      personalProducts: <Product>[],
    );
    final provider = ShoppingProvider(userRepository: repository);
    provider.setCurrentUser('owner-1', isOffline: false);

    const onlineBoxName = 'shopping_lists_online_cache';
    if (Hive.isBoxOpen(onlineBoxName)) {
      await Hive.box(onlineBoxName).clear();
    }

    await provider.saveToStorage();

    expect(provider.shoppingLists.keys, ['Lista 6']);
    expect(provider.isSharedList('Lista 6'), isTrue);
    expect(repository.savedPersonalLists, isEmpty);
  });

  test('keeps an exact-name empty personal list under a stable local alias', () async {
    final sharedProduct = Product(id: 'shared-pan', name: 'Pan', lastAdded: DateTime(2025, 1, 1));
    final repository = _LegacyCopyRepository(
      sharedProduct,
      sharedOwnerUid: 'owner-2',
      personalListName: 'Lista 6',
      personalProducts: <Product>[],
    );
    final provider = ShoppingProvider(userRepository: repository);
    provider.setCurrentUser('owner-1', isOffline: false);

    const onlineBoxName = 'shopping_lists_online_cache';
    if (Hive.isBoxOpen(onlineBoxName)) {
      await Hive.box(onlineBoxName).clear();
    }

    await provider.saveToStorage();

    expect(provider.shoppingLists.keys, containsAll(['Lista 6', 'Lista 6 (personal)']));
    expect(provider.isSharedList('Lista 6'), isTrue);
    expect(provider.isSharedList('Lista 6 (personal)'), isFalse);
  });

  test('deleting a list removes it and updates the selected list', () async {
    final provider = ShoppingProvider(userRepository: FakeUserRepository());
    provider.createList(name: 'Mercadona');
    provider.createList(name: 'Aldi');
    provider.createList(name: 'Abuela');

    provider.selectList('Aldi');
    await provider.removeList('Aldi');

    expect(provider.shoppingLists.keys.toList(), ['Mercadona', 'Abuela']);
    expect(provider.selectedListName, 'Mercadona');
  });

  test('keeps an owned shared list when its remote deletion fails', () async {
    final fakeRepo = FakeUserRepository()..failSharedDelete = true;
    final provider = ShoppingProvider(userRepository: fakeRepo);
    provider.createList(name: 'Lista compartida');
    provider.selectList('Lista compartida');
    provider.setCurrentUser('owner-1', isOffline: false);
    await provider.shareSelectedListWithEmail('persona@ejemplo.com');

    await expectLater(provider.removeList('Lista compartida'), throwsException);

    expect(provider.shoppingLists.containsKey('Lista compartida'), isTrue);
    expect(provider.sharedListIdFor('Lista compartida'), isNotNull);
    expect(provider.canManageList('Lista compartida'), isTrue);
  });

  test('sharing the same list with multiple users is allowed', () async {
    final fakeRepo = FakeUserRepository();
    final provider = ShoppingProvider(userRepository: fakeRepo);

    provider.createList(name: 'Mas');
    provider.selectList('Mas');
    provider.setCurrentUser('owner-1', isOffline: false);

    await provider.shareSelectedListWithEmail('a@a.com');
    await provider.shareSelectedListWithEmail('c@c.com');

    expect(fakeRepo.emails, ['a@a.com', 'c@c.com']);
    expect(provider.sharedListIdFor('Mas'), isNotNull);
  });
}
