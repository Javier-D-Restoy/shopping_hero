import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shopping_hero/core/models/product_model.dart';
import 'package:shopping_hero/core/models/product_sort_option.dart';
import 'package:shopping_hero/core/models/share_invitation_model.dart';
import 'package:shopping_hero/core/services/user_repository.dart';

enum ShoppingSyncStatus { offline, syncing, synced, error }

class ShoppingProvider extends ChangeNotifier {
  ShoppingProvider({UserRepository? userRepository}) : _userRepository = userRepository ?? UserRepository();

  static const String _guestBoxName = 'shopping_lists_guest';
  static const String _onlineCacheBoxName = 'shopping_lists_online_cache';

  final UserRepository _userRepository;
  String? _currentUid;
  String _currentBoxName = _guestBoxName;
  Box? _box;
  bool _isOfflineMode = true;
  final Map<String, DateTime> _listUpdatedAt = {};
  final Map<String, String> _listIds = {};
  final Map<String, String> _sharedListIds = {};
  final Map<String, Set<String>> _sharedListMembers = {};
  final Map<String, String> _sharedListOwners = {};
  final Map<String, String> _canonicalListNames = {};
  final Map<String, DateTime> _listCreatedAt = {};
  final List<String> _listOrder = [];
  bool _hasManualListOrder = false;
  final Map<String, Map<String, DateTime>> _deletedSharedProducts = {};
  final Map<String, DateTime> _deletedLists = {};
  final Map<String, StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>> _sharedListSubscriptions = {};
  DateTime? _lastAutomaticSharedSync;
  Timer? _automaticSharedSyncTimer;
  bool _automaticSharedSyncInProgress = false;
  final Map<String, Map<String, dynamic>> _pendingSharedSnapshots = {};

  /// Temporizador exclusivo para el guardado diferido en Firestore (Debounce)
  Timer? _pendingFirestoreTimer;
  Future<void> _pendingHiveWrite = Future<void>.value();
  Future<void> _pendingCloudSave = Future<void>.value();
  Future<void> _pendingFullSave = Future<void>.value();
  int _persistenceRevision = 0;

  ShoppingSyncStatus _syncStatus = ShoppingSyncStatus.offline;
  String? _syncErrorCode;
  DateTime? _lastSyncedAt;

  final Map<String, Map<String, List<Product>>> _shoppingLists = {};

  /// Categorías específicas por cada lista. Mantiene 'Genérico' siempre presente.
  final Map<String, List<String>> _listCategories = {};

  /// Colores elegidos por el usuario (lista -> categoría -> ARGB). Preferencia puramente local.
  final Map<String, Map<String, int>> _categoryColorOverrides = {};

  /// Criterio de orden elegido para cada lista (preferencia puramente local).
  final Map<String, ProductSortOption> _sortOptionForList = {};

  /// Criterio de orden elegido para productos frecuentes de cada lista.
  final Map<String, FrequentSortOption> _frequentSortOptionForList = {};

  String _selectedListName = '';

  List<String> _customCategories = ['Genérico'];
  List<String> get customCategories => List.unmodifiable(_customCategories);

  bool get isOfflineMode => _isOfflineMode;
  ShoppingSyncStatus get syncStatus => _syncStatus;
  String? get syncErrorCode => _syncErrorCode;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  bool isSharedList(String listName) => _sharedListIds.containsKey(listName);
  bool hasAcceptedCollaborators(String listName) {
    final listId = _sharedListIds[listName];
    return listId != null && (_sharedListMembers[listId]?.length ?? 0) > 1;
  }

  String? sharedListIdFor(String listName) => _sharedListIds[listName];
  bool canManageList(String listName) =>
      !isSharedList(listName) || (_currentUid != null && _sharedListOwners[listName] == _currentUid);

  ProductSortOption sortOptionForList(String listName) => _sortOptionForList[listName] ?? ProductSortOption.dateDesc;

  void setSortOptionForList(String listName, ProductSortOption option) {
    _sortOptionForList[listName] = option;
    notifyListeners();
    unawaited(_persistSortOptions());
  }

  FrequentSortOption frequentSortOptionForList(String listName) =>
      _frequentSortOptionForList[listName] ?? FrequentSortOption.frequency;

  FrequentSortOption get frequentSortOption => frequentSortOptionForList(_selectedListName);

  void setFrequentSortOption(String listName, FrequentSortOption option) {
    _frequentSortOptionForList[listName] = option;
    notifyListeners();
    unawaited(_persistSortOptions());
  }

  Future<void> _persistSortOptions() async {
    if (_box == null) return;
    await _box!.put('sort_options', _sortOptionForList.map((listName, option) => MapEntry(listName, option.name)));
    await _box!.put(
      'frequent_sort_options',
      _frequentSortOptionForList.map((listName, option) => MapEntry(listName, option.name)),
    );
  }

  /// Devuelve las categorías de una lista específica asegurando 'Genérico' al final.
  List<String> categoriesForList(String listName) {
    final categories = List<String>.from(_listCategories[listName] ?? []);

    if (!categories.contains('Genérico')) {
      categories.add('Genérico');
    }

    final isShared = isSharedList(listName);
    final products = activeProductsForList(listName) + frequentProductsForList(listName);
    for (final product in products) {
      final cat = product.getCategory(isShared: isShared).trim();
      if (cat.isNotEmpty && !categories.contains(cat)) {
        final genericIdx = categories.indexOf('Genérico');
        if (genericIdx != -1) {
          categories.insert(genericIdx, cat);
        } else {
          categories.add(cat);
        }
      }
    }

    _listCategories[listName] = categories;
    return categories;
  }

  @override
  void dispose() {
    _pendingFirestoreTimer?.cancel();
    _automaticSharedSyncTimer?.cancel();
    for (final subscription in _sharedListSubscriptions.values) {
      unawaited(subscription.cancel());
    }
    _sharedListSubscriptions.clear();
    super.dispose();
  }

  // Future<void> leaveSharedList(String listName) async {  // Antigua
  //   if (_currentUid == null) {
  //     throw Exception(
  //       'Necesitas iniciar sesión para desvincularte de la lista',
  //     );
  //   }

  //   final cleanedName = listName.trim();
  //   final sharedListId = _sharedListIds[cleanedName];

  //   if (sharedListId == null) return;

  //   if (_sharedListOwners[cleanedName] == _currentUid) {
  //     throw Exception('El propietario no puede desvincularse de la lista');
  //   }

  //   await _userRepository.removeMemberFromSharedList(
  //     listId: sharedListId,
  //     uid: _currentUid!,
  //   );

  //   _shoppingLists.remove(cleanedName);
  //   _listCategories.remove(cleanedName);
  //   _sharedListIds.remove(cleanedName);
  //   _sharedListOwners.remove(cleanedName);
  //   _deletedSharedProducts.remove(sharedListId);
  //   _listUpdatedAt.remove(cleanedName);
  //   _listIds.remove(cleanedName);

  //   if (_selectedListName == cleanedName) {
  //     _selectedListName = _shoppingLists.keys.isNotEmpty
  //         ? _shoppingLists.keys.first
  //         : '';
  //   }

  //   notifyListeners();
  //   await saveToStorage(mergeCloud: false);
  // }

  Future<void> leaveSharedList(String listName) async {
    if (_currentUid == null) {
      throw Exception('Necesitas iniciar sesión para desvincularte de la lista');
    }

    final cleanedName = listName.trim();
    final sharedListId = _sharedListIds[cleanedName];

    if (sharedListId == null) return;

    if (_sharedListOwners[cleanedName] == _currentUid) {
      throw Exception('El propietario no puede desvincularse de la lista');
    }

    // 1. Cancelar el listener de Firestore de esta lista compartida inmediatamente
    final subscription = _sharedListSubscriptions.remove(sharedListId);
    if (subscription != null) {
      await subscription.cancel();
    }
    _pendingSharedSnapshots.remove(sharedListId);

    // 2. Eliminar al usuario del documento en Firestore
    await _userRepository.removeMemberFromSharedList(listId: sharedListId, uid: _currentUid!);

    // 3. Limpiar todas las referencias locales
    _shoppingLists.remove(cleanedName);
    _listCategories.remove(cleanedName);
    _sharedListIds.remove(cleanedName);
    _sharedListMembers.remove(sharedListId);
    _sharedListOwners.remove(cleanedName);
    _untrackList(cleanedName);
    _deletedSharedProducts.remove(sharedListId);
    _listUpdatedAt.remove(cleanedName);
    _listIds.remove(cleanedName);

    if (_selectedListName == cleanedName) {
      _selectedListName = orderedListNames.isNotEmpty ? orderedListNames.first : '';
    }

    notifyListeners();

    // 4. Persistir los cambios localmente en Hive inmediatamente
    await _persistHiveCache();
  }

  Future<void> shareSelectedListWithEmail(String email) async {
    await shareListWithEmail(_selectedListName, email);
  }

  Future<void> shareListWithEmail(String listName, String email) async {
    if (_currentUid == null || _isOfflineMode) {
      throw Exception('Necesitas iniciar sesión para compartir una lista');
    }

    final list = _shoppingLists[listName];
    if (list == null) {
      throw Exception('No se encontró la lista seleccionada');
    }

    final listId = await _userRepository.shareShoppingList(
      ownerUid: _currentUid!,
      listName: _canonicalListNames[listName] ?? listName,
      recipientEmail: email,
      activeProducts: list['active'] ?? <Product>[],
      frequentProducts: list['frequent'] ?? <Product>[],
      categories: categoriesForList(listName),
      localUpdatedAt: _listUpdatedAt[listName] ?? DateTime.now(),
      preferredListId: _listIds[listName],
    );

    _sharedListIds[listName] = listId;
    _sharedListOwners[listName] = _currentUid!;
    _trackList(listName, canonicalName: _canonicalListNames[listName] ?? listName);
    _listIds.remove(listName);
    _touchList(listName);
    notifyListeners();
    await _persistHiveCache();
    await _syncSharedListListeners();
  }

  Future<List<ShareInvitation>> getPendingShareInvitations() async {
    final uid = _currentUid;
    if (_isOfflineMode || uid == null || uid.isEmpty) {
      return <ShareInvitation>[];
    }

    return _userRepository.getPendingShareInvitations(uid);
  }

  Stream<int> watchPendingShareInvitationCount() {
    final uid = _currentUid;
    if (_isOfflineMode || uid == null || uid.isEmpty) {
      return Stream<int>.value(0);
    }

    return _userRepository.watchPendingShareInvitationCount(uid);
  }

  Future<void> respondToShareInvitation({required String listId, required bool accept}) async {
    final uid = _currentUid;
    if (_isOfflineMode || uid == null || uid.isEmpty) {
      throw Exception('Necesitas iniciar sesión para responder');
    }

    await _userRepository.respondToShareInvitation(uid: uid, listId: listId, accept: accept);
    if (accept) {
      await refreshFromCloud();
    }
  }

  void _setSyncStatus(ShoppingSyncStatus status, {DateTime? syncedAt, String? errorCode}) {
    _syncStatus = status;
    _syncErrorCode = status == ShoppingSyncStatus.error ? errorCode : null;
    if (syncedAt != null) {
      _lastSyncedAt = syncedAt;
    }
    notifyListeners();
  }

  static List<Product> _mergeProductLists(List<Product> local, List<Product> cloud) {
    final byName = <String, Product>{};

    for (final product in [...local, ...cloud]) {
      final key = product.name.trim().toLowerCase();
      final existing = byName[key];

      if (existing == null) {
        byName[key] = product;
        continue;
      }

      final existingIsNewer = existing.modifiedAt.isAfter(product.modifiedAt);
      byName[key] = existingIsNewer ? existing : product;
    }

    final merged = byName.values.toList();
    merged.sort((a, b) => b.lastAdded.compareTo(a.lastAdded));
    return merged;
  }

  static Map<String, List<Product>> _mergeListCategories(
    Map<String, List<Product>> winnerList,
    Map<String, List<Product>> otherList,
  ) {
    final winnerActive = winnerList['active'] ?? <Product>[];
    final winnerFrequent = winnerList['frequent'] ?? <Product>[];
    final winnerActiveNames = winnerActive.map((product) => product.name.trim().toLowerCase()).toSet();
    final winnerFrequentNames = winnerFrequent.map((product) => product.name.trim().toLowerCase()).toSet();
    final winnerActiveIds = winnerActive.map((product) => product.id).toSet();
    final winnerFrequentIds = winnerFrequent.map((product) => product.id).toSet();

    final otherActive = (otherList['active'] ?? <Product>[])
        .where(
          (product) =>
              !winnerFrequentNames.contains(product.name.trim().toLowerCase()) && !winnerActiveIds.contains(product.id),
        )
        .toList();
    final otherFrequent = (otherList['frequent'] ?? <Product>[])
        .where(
          (product) =>
              !winnerActiveNames.contains(product.name.trim().toLowerCase()) && !winnerFrequentIds.contains(product.id),
        )
        .toList();

    return {
      'active': _mergeProductLists(winnerActive, otherActive),
      'frequent': _mergeProductLists(winnerFrequent, otherFrequent),
    };
  }

  static Map<String, Map<String, List<Product>>> mergeShoppingListsForSync(
    Map<String, Map<String, List<Product>>> local,
    Map<String, Map<String, List<Product>>> cloud, {
    Map<String, DateTime>? localUpdatedAt,
    Map<String, DateTime>? cloudUpdatedAt,
    Map<String, String>? localListIds,
    Map<String, String>? cloudListIds,
    Map<String, DateTime>? deletedLists,
  }) {
    final result = <String, Map<String, List<Product>>>{};
    final tombstones = deletedLists ?? {};
    final localById = <String, MapEntry<String, Map<String, List<Product>>>>{};
    final cloudById = <String, MapEntry<String, Map<String, List<Product>>>>{};
    final seenIds = <String>{};

    String resolveListId(String name, Map<String, String>? listIds) {
      final value = listIds?[name] ?? name;
      return value.trim();
    }

    for (final entry in local.entries) {
      final id = resolveListId(entry.key, localListIds);
      if (id.isNotEmpty) {
        localById[id] = entry;
      }
    }

    for (final entry in cloud.entries) {
      final id = resolveListId(entry.key, cloudListIds);
      if (id.isNotEmpty) {
        cloudById[id] = entry;
      }
    }

    final allIds = <String>{...localById.keys, ...cloudById.keys};

    for (final id in allIds) {
      seenIds.add(id);
      final localEntry = localById[id];
      final cloudEntry = cloudById[id];
      final localList = localEntry?.value ?? {'active': <Product>[], 'frequent': <Product>[]};
      final cloudList = cloudEntry?.value ?? {'active': <Product>[], 'frequent': <Product>[]};

      final localTs = localUpdatedAt?[localEntry?.key ?? id] ?? DateTime.fromMillisecondsSinceEpoch(0);
      final cloudTs = cloudUpdatedAt?[cloudEntry?.key ?? id] ?? DateTime.fromMillisecondsSinceEpoch(0);
      final tombstoneTs = tombstones[id];

      if (tombstoneTs != null && tombstoneTs.isAfter(localTs) && tombstoneTs.isAfter(cloudTs)) {
        continue;
      }

      final Map<String, List<Product>> chosenList;
      final String preferredName;

      if (cloudTs.isAfter(localTs)) {
        chosenList = cloudList;
        preferredName = cloudEntry?.key ?? id;
      } else if (localTs.isAfter(cloudTs)) {
        chosenList = localList;
        preferredName = localEntry?.key ?? id;
      } else {
        chosenList = _mergeListCategories(localList, cloudList);
        preferredName = cloudEntry?.key ?? (localEntry?.key ?? id);
      }

      result[preferredName] = {
        'active': List<Product>.from(chosenList['active'] ?? <Product>[]),
        'frequent': List<Product>.from(chosenList['frequent'] ?? <Product>[]),
      };
    }

    final fallbackLocalNames = local.keys.where((name) {
      final id = resolveListId(name, localListIds);
      return !seenIds.contains(id);
    });

    for (final listName in fallbackLocalNames) {
      final listId = resolveListId(listName, localListIds);
      final tombstoneTs = tombstones[listId];
      final localList = local[listName] ?? {'active': <Product>[], 'frequent': <Product>[]};
      final localTs = localUpdatedAt?[listName] ?? DateTime.fromMillisecondsSinceEpoch(0);

      if (tombstoneTs != null && tombstoneTs.isAfter(localTs)) {
        continue;
      }

      final mergedActive = _mergeProductLists(localList['active'] ?? <Product>[], <Product>[]);
      final mergedFrequent = _mergeProductLists(localList['frequent'] ?? <Product>[], <Product>[]);

      result[listName] = {'active': mergedActive, 'frequent': mergedFrequent};
    }

    final fallbackCloudNames = cloud.keys.where((name) {
      final id = resolveListId(name, cloudListIds);
      return !seenIds.contains(id);
    });

    for (final listName in fallbackCloudNames) {
      final listId = resolveListId(listName, cloudListIds);
      final tombstoneTs = tombstones[listId];
      final cloudList = cloud[listName] ?? {'active': <Product>[], 'frequent': <Product>[]};
      final cloudTs = cloudUpdatedAt?[listName] ?? DateTime.fromMillisecondsSinceEpoch(0);

      if (tombstoneTs != null && tombstoneTs.isAfter(cloudTs)) {
        continue;
      }

      final mergedActive = _mergeProductLists(cloudList['active'] ?? <Product>[], <Product>[]);
      final mergedFrequent = _mergeProductLists(cloudList['frequent'] ?? <Product>[], <Product>[]);

      result[listName] = {'active': mergedActive, 'frequent': mergedFrequent};
    }

    return result;
  }

  // ---------------------------------------------- ][ ALMACENAMIENTO EN HIVE / PERSISTENCIA ][ ---------------------------------------------- //

  Future<void> init({bool isOffline = true}) async {
    _isOfflineMode = isOffline;
    _currentBoxName = isOffline ? _guestBoxName : _onlineCacheBoxName;

    try {
      if (!Hive.isBoxOpen(_currentBoxName)) {
        _box = await Hive.openBox(_currentBoxName);
      } else {
        _box = Hive.box(_currentBoxName);
      }
    } catch (_) {
      _box = null;
    }

    await loadCategories();

    if (_box == null) return;

    final storedData = _box!.get('shopping_lists');
    final storedListIds = _box!.get('shopping_list_ids');
    final storedDeletedLists = _box!.get('deleted_lists');
    final storedSharedListIds = _box!.get('shared_list_ids');
    final storedSharedListOwners = _box!.get('shared_list_owners');
    final storedCanonicalListNames = _box!.get('canonical_list_names');
    final storedListOrder = _box!.get('list_order');
    final storedListCreatedAt = _box!.get('list_created_at');
    final storedListUpdatedAt = _box!.get('list_updated_at');
    _hasManualListOrder = _box!.get('has_manual_list_order', defaultValue: false) as bool;
    final storedDeletedSharedProducts = _box!.get('deleted_shared_products');
    final storedListCategories = _box!.get('list_categories');
    final storedCategoryColors = _box!.get('category_colors');
    final storedSortOptions = _box!.get('sort_options');
    final storedFrequentSortOptions = _box!.get('frequent_sort_options');

    if (storedSortOptions is Map) {
      for (final entry in storedSortOptions.entries) {
        if (entry.key is! String || entry.value is! String) continue;
        final option = ProductSortOption.values.firstWhere(
          (value) => value.name == entry.value,
          orElse: () => ProductSortOption.dateDesc,
        );
        _sortOptionForList[entry.key as String] = option;
      }
    }

    if (storedFrequentSortOptions is Map) {
      for (final entry in storedFrequentSortOptions.entries) {
        if (entry.key is! String || entry.value is! String) continue;
        final option = FrequentSortOption.values.firstWhere(
          (value) => value.name == entry.value,
          orElse: () => FrequentSortOption.frequency,
        );
        _frequentSortOptionForList[entry.key as String] = option;
      }
    }

    if (storedSharedListIds is Map) {
      for (final entry in storedSharedListIds.entries) {
        if (entry.key is String && entry.value is String) {
          _sharedListIds[entry.key as String] = entry.value as String;
        }
      }
    }

    if (storedListCategories is Map) {
      for (final entry in storedListCategories.entries) {
        if (entry.key is String && entry.value is List) {
          _listCategories[entry.key as String] = (entry.value as List).map((e) => e.toString()).toList();
        }
      }
    }

    _categoryColorOverrides.clear();
    if (storedCategoryColors is Map) {
      for (final entry in storedCategoryColors.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        final colors = <String, int>{};
        for (final colorEntry in (entry.value as Map).entries) {
          if (colorEntry.key is String && colorEntry.value is int) {
            colors[colorEntry.key as String] = colorEntry.value as int;
          }
        }
        if (colors.isNotEmpty) {
          _categoryColorOverrides[entry.key as String] = colors;
        }
      }
    }

    if (storedSharedListOwners is Map) {
      for (final entry in storedSharedListOwners.entries) {
        if (entry.key is String && entry.value is String) {
          _sharedListOwners[entry.key as String] = entry.value as String;
        }
      }
    }

    if (storedCanonicalListNames is Map) {
      for (final entry in storedCanonicalListNames.entries) {
        if (entry.key is String && entry.value is String) {
          _canonicalListNames[entry.key as String] = entry.value as String;
        }
      }
    }

    if (storedListOrder is List) {
      _listOrder
        ..clear()
        ..addAll(storedListOrder.whereType<String>());
    }

    if (storedListCreatedAt is Map) {
      for (final entry in storedListCreatedAt.entries) {
        if (entry.key is String && entry.value is int) {
          _listCreatedAt[entry.key as String] = DateTime.fromMillisecondsSinceEpoch(entry.value as int);
        }
      }
    }

    if (storedListUpdatedAt is Map) {
      for (final entry in storedListUpdatedAt.entries) {
        if (entry.key is String && entry.value is int) {
          _listUpdatedAt[entry.key as String] = DateTime.fromMicrosecondsSinceEpoch(entry.value as int);
        }
      }
    }

    if (storedDeletedSharedProducts is Map) {
      for (final entry in storedDeletedSharedProducts.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        final deletedProducts = <String, DateTime>{};
        for (final productEntry in (entry.value as Map).entries) {
          final value = productEntry.value;
          DateTime? deletedAt;
          if (value is int) {
            deletedAt = DateTime.fromMillisecondsSinceEpoch(value);
          } else if (value is Timestamp) {
            deletedAt = value.toDate();
          }
          if (productEntry.key is String && deletedAt != null) {
            deletedProducts[productEntry.key as String] = deletedAt;
          }
        }
        _deletedSharedProducts[entry.key as String] = deletedProducts;
      }
    }

    if (storedListIds is Map) {
      for (final entry in storedListIds.entries) {
        if (entry.key is String && entry.value is String) {
          _listIds[entry.key as String] = entry.value as String;
        }
      }
    }

    if (storedDeletedLists is Map) {
      for (final entry in storedDeletedLists.entries) {
        if (entry.key is String && entry.value is int) {
          _deletedLists[entry.key as String] = DateTime.fromMillisecondsSinceEpoch(entry.value as int);
        }
      }
    }

    if (storedData is Map) {
      final restoredLists = <String, Map<String, List<Product>>>{};

      for (final entry in storedData.entries) {
        if (entry.key is! String) continue;
        final key = entry.key as String;
        final val = entry.value;

        if (val is Map) {
          final categoryMap = <String, List<Product>>{};
          for (final catEntry in val.entries) {
            if (catEntry.key is String && catEntry.value is List) {
              final productList = (catEntry.value as List)
                  .map((item) {
                    if (item is Map) {
                      final map = item.map((k, v) => MapEntry(k.toString(), v));
                      return Product.fromMapHive(map);
                    }
                    return null;
                  })
                  .whereType<Product>()
                  .toList();
              categoryMap[catEntry.key as String] = productList;
            }
          }
          restoredLists[key] = categoryMap;
        }
      }

      if (restoredLists.isNotEmpty) {
        _shoppingLists
          ..clear()
          ..addAll(restoredLists);

        final dataToSave = <String, Map<String, List<Map<String, dynamic>>>>{};
        for (final entry in _shoppingLists.entries) {
          dataToSave[entry.key] = {
            for (final catEntry in entry.value.entries) catEntry.key: catEntry.value.map((p) => p.toMapHive()).toList(),
          };
        }

        await _box!.put('shopping_lists', dataToSave);
      }

      if (_listIds.isEmpty) {
        for (final listName in _shoppingLists.keys) {
          _listIds[listName] =
              _listIds[listName] ?? 'list_${DateTime.now().millisecondsSinceEpoch}_${listName.hashCode}';
        }
      }

      await _box!.put('shopping_list_ids', _listIds);
      await _box!.put('deleted_lists', _deletedLists.map((key, value) => MapEntry(key, value.millisecondsSinceEpoch)));
    }

    for (final listEntry in _shoppingLists.entries) {
      final listName = listEntry.key;
      final isShared = isSharedList(listName);
      final listCategories = _listCategories.putIfAbsent(listName, () => ['Genérico']);

      for (final catMap in listEntry.value.values) {
        for (final product in catMap) {
          final prodCat = product.getCategory(isShared: isShared).trim();
          if (prodCat.isNotEmpty && !listCategories.contains(prodCat)) {
            final genericIdx = listCategories.indexOf('Genérico');
            if (genericIdx != -1) {
              listCategories.insert(genericIdx, prodCat);
            } else {
              listCategories.add(prodCat);
            }
          }
        }
      }

      if (!listCategories.contains('Genérico')) {
        listCategories.add('Genérico');
      }
    }

    _ensureListOrder();
    final storedSelectedList = _box!.get('selected_list_name');
    if (storedSelectedList is String && _shoppingLists.containsKey(storedSelectedList)) {
      _selectedListName = storedSelectedList;
    } else if (_shoppingLists.isNotEmpty) {
      _selectedListName = orderedListNames.first;
    } else {
      _selectedListName = '';
    }

    for (final name in _shoppingLists.keys) {
      _canonicalListNames.putIfAbsent(name, () => name);
    }
    notifyListeners();
  }

  Future<void> setCurrentUser(String? uid, {required bool isOffline}) async {
    _currentUid = uid;
    _isOfflineMode = isOffline;
    _setSyncStatus(isOffline ? ShoppingSyncStatus.offline : ShoppingSyncStatus.syncing);

    if (!isOffline && uid == null) {
      _currentUid = null;
    }
  }

  Future<void> clearCurrentUser() async {
    _persistenceRevision++;
    _pendingFirestoreTimer?.cancel();
    _pendingFirestoreTimer = null;
    await _pendingFullSave;
    await _pendingCloudSave;
    await _pendingHiveWrite;
    await _cancelSharedListListeners();
    _pendingSharedSnapshots.clear();
    _currentUid = null;
    _isOfflineMode = true;
    _setSyncStatus(ShoppingSyncStatus.offline);
  }

  Map<String, Map<String, List<Product>>> _sanitizeForCloud(Map<String, Map<String, List<Product>>> source) {
    final result = <String, Map<String, List<Product>>>{};

    for (final entry in source.entries) {
      final active = entry.value['active'] ?? <Product>[];
      final frequent = entry.value['frequent'] ?? <Product>[];

      result[entry.key] = {'active': List<Product>.from(active), 'frequent': List<Product>.from(frequent)};
    }

    return result;
  }

  Future<void> _saveListsToFirestore(String uid) async {
    if (_isOfflineMode || uid.isEmpty) return;

    final ownedLists = Map<String, Map<String, List<Product>>>.fromEntries(
      _shoppingLists.entries.where((entry) => !isSharedList(entry.key)),
    );
    final sanitized = _sanitizeForCloud(ownedLists);

    await _userRepository.saveShoppingLists(
      uid: uid,
      shoppingLists: sanitized,
      listCategories: _listCategories,
      listUpdatedAt: Map<String, DateTime>.from(_listUpdatedAt),
      listIds: Map<String, String>.from(_listIds),
      canonicalListNames: Map<String, String>.from(_canonicalListNames),
      listCreatedAt: Map<String, DateTime>.from(_listCreatedAt),
      deletedLists: Map<String, DateTime>.from(_deletedLists),
    );

    for (final entry in _sharedListIds.entries) {
      final list = _shoppingLists[entry.key];
      if (list == null) continue;
      await _userRepository.saveSharedShoppingList(
        listId: entry.value,
        name: _canonicalListNames[entry.key] ?? entry.key,
        active: list['active'] ?? <Product>[],
        frequent: list['frequent'] ?? <Product>[],
        updatedAt: _listUpdatedAt[entry.key] ?? DateTime.now(),
        categories: _listCategories[entry.key],
        deletedProductTimestamps: _deletedSharedProducts[entry.value],
      );
    }
  }

  void _touchList(String listName) {
    _listUpdatedAt[listName] = DateTime.now();
  }

  /// Método central de persistencia: guarda en Hive INMEDIATAMENTE
  /// y programa la subida a Firestore tras 10 segundos de inactividad.
  void _persistState() {
    final revision = ++_persistenceRevision;
    _pendingHiveWrite = _pendingHiveWrite.then((_) => _persistHiveCache());

    if (!_isOfflineMode && _currentUid != null && _currentUid!.isNotEmpty) {
      _setSyncStatus(ShoppingSyncStatus.syncing);
    }

    unawaited(
      _pendingHiveWrite.then((_) {
        if (revision == _persistenceRevision) {
          _scheduleFirestoreSave(revision);
        }
      }),
    );
  }

  /// Escribe la caché de Hive en memoria de forma inmediata.
  Future<void> _persistHiveCache() async {
    if (_box == null || !_box!.isOpen) return;

    try {
      final dataToSave = <String, Map<String, List<Map<String, dynamic>>>>{};
      for (final entry in _shoppingLists.entries) {
        dataToSave[entry.key] = {
          for (final category in entry.value.entries)
            category.key: category.value.map((product) => product.toMapHive()).toList(),
        };
      }

      for (final listName in _shoppingLists.keys) {
        _listCategories[listName] ??= ['Genérico'];
        if (!_listCategories[listName]!.contains('Genérico')) {
          _listCategories[listName]!.add('Genérico');
        }
      }

      await _box!.put('shopping_lists', dataToSave);
      await _box!.put('list_categories', _listCategories);
      _categoryColorOverrides.removeWhere((listName, _) => !_shoppingLists.containsKey(listName));
      await _box!.put('category_colors', _categoryColorOverrides);
      await _box!.put('selected_list_name', _selectedListName);
      await _box!.put('shared_list_ids', _sharedListIds);
      await _box!.put('shared_list_owners', _sharedListOwners);
      await _box!.put('canonical_list_names', _canonicalListNames);
      _ensureListOrder();
      await _box!.put('list_order', _listOrder);
      await _box!.put(
        'list_created_at',
        _listCreatedAt.map((key, value) => MapEntry(key, value.millisecondsSinceEpoch)),
      );
      await _box!.put(
        'list_updated_at',
        _listUpdatedAt.map((key, value) => MapEntry(key, value.microsecondsSinceEpoch)),
      );
      await _box!.put('has_manual_list_order', _hasManualListOrder);
      await _box!.put('shopping_list_ids', _listIds);
      await _box!.put('deleted_lists', _deletedLists.map((key, value) => MapEntry(key, value.millisecondsSinceEpoch)));
      await _box!.put(
        'deleted_shared_products',
        _deletedSharedProducts.map(
          (listId, products) => MapEntry(
            listId,
            products.map((productId, deletedAt) => MapEntry(productId, deletedAt.millisecondsSinceEpoch)),
          ),
        ),
      );
    } catch (e) {
      debugPrint('Error guardando en Hive: $e');
    }
  }

  /// Maneja el temporizador de 10s para Firestore.
  void _scheduleFirestoreSave(int revision) {
    _pendingFirestoreTimer?.cancel();
    _pendingFirestoreTimer = null;
    if (_isOfflineMode || _currentUid == null || _currentUid!.isEmpty) return;

    _pendingFirestoreTimer = Timer(const Duration(seconds: 10), () {
      _pendingFirestoreTimer = null;
      _pendingCloudSave = _syncPendingChanges(revision);
      unawaited(_pendingCloudSave);
    });
  }

  Future<void> _syncPendingChanges(int revision) async {
    final uid = _currentUid;
    if (revision != _persistenceRevision || _isOfflineMode || uid == null || uid.isEmpty) {
      return;
    }

    try {
      await _pendingHiveWrite;
      if (revision != _persistenceRevision || _isOfflineMode || _currentUid != uid) {
        return;
      }

      await _saveListsToFirestore(uid);
      if (revision == _persistenceRevision && !_isOfflineMode && _currentUid == uid) {
        _setSyncStatus(ShoppingSyncStatus.synced, syncedAt: DateTime.now());
      }
    } catch (error) {
      if (revision == _persistenceRevision && !_isOfflineMode && _currentUid == uid) {
        _setSyncStatus(ShoppingSyncStatus.error, errorCode: error is FirebaseException ? error.code : null);
      }
    }
  }

  Future<void> syncNow() async {
    _pendingFirestoreTimer?.cancel();
    _pendingFirestoreTimer = null;
    await refreshFromCloud();
  }

  Future<void> _loadListsFromFirestore(String uid) async {
    if (_isOfflineMode || uid.isEmpty) return;

    _setSyncStatus(ShoppingSyncStatus.syncing);

    try {
      await saveToStorage(mergeCloud: true);

      if (_shoppingLists.isNotEmpty) {
        if (!_shoppingLists.containsKey(_selectedListName)) {
          _selectedListName = orderedListNames.first;
        }
      } else {
        _selectedListName = '';
      }

      await _syncSharedListListeners();
      notifyListeners();
    } catch (_) {
      _setSyncStatus(ShoppingSyncStatus.error);
    }
  }

  Future<void> refreshFromCloud() async {
    if (_isOfflineMode || _currentUid == null || _currentUid!.isEmpty) {
      return;
    }

    await _loadListsFromFirestore(_currentUid!);
  }

  // Funcion Antigua
  // Future<void> _syncSharedListListeners() async {
  //   if (_isOfflineMode || _currentUid == null) {
  //     await _cancelSharedListListeners();
  //     return;
  //   }

  //   final activeIds = _sharedListIds.values.toSet();
  //   for (final entry in _sharedListSubscriptions.entries.toList()) {
  //     if (!activeIds.contains(entry.key)) {
  //       await entry.value.cancel();
  //       _sharedListSubscriptions.remove(entry.key);
  //     }
  //   }

  //   for (final listId in activeIds) {
  //     if (_sharedListSubscriptions.containsKey(listId)) continue;

  //     try {
  //       final subscription = FirebaseFirestore.instance
  //           .collection('sharedShoppingLists')
  //           .doc(listId)
  //           .snapshots()
  //           .listen(_onSharedListSnapshot);
  //       _sharedListSubscriptions[listId] = subscription;
  //     } catch (_) {}
  //   }
  // }

  // Funcion Nueva
  Future<void> _syncSharedListListeners() async {
    if (_isOfflineMode || _currentUid == null) {
      await _cancelSharedListListeners();
      return;
    }

    final activeIds = _sharedListIds.values.toSet();
    for (final entry in _sharedListSubscriptions.entries.toList()) {
      if (!activeIds.contains(entry.key)) {
        await entry.value.cancel();
        _sharedListSubscriptions.remove(entry.key);
      }
    }

    for (final listId in activeIds) {
      if (_sharedListSubscriptions.containsKey(listId)) continue;

      try {
        final subscription = FirebaseFirestore.instance
            .collection('sharedShoppingLists')
            .doc(listId)
            .snapshots()
            .listen(
              _onSharedListSnapshot,
              onError: (error) {
                // Al eliminar el documento en Firestore, la regla de seguridad del cliente
                // deniega el acceso y lanza un error. Esto desencadena la eliminación local.
                unawaited(_handleSharedListDeletedByOwner(listId));
              },
            );
        _sharedListSubscriptions[listId] = subscription;
      } catch (_) {}
    }
  }

  Future<void> _cancelSharedListListeners() async {
    _automaticSharedSyncTimer?.cancel();
    _automaticSharedSyncTimer = null;
    for (final subscription in _sharedListSubscriptions.values) {
      await subscription.cancel();
    }
    _sharedListSubscriptions.clear();
  }

  // Antigua funcion
  // void _onSharedListSnapshot(DocumentSnapshot<Map<String, dynamic>> snapshot) {
  //   if (!snapshot.exists || snapshot.data() == null || _isOfflineMode) return;

  //   _pendingSharedSnapshots[snapshot.id] = snapshot.data()!;

  //   final now = DateTime.now();
  //   final lastSync = _lastAutomaticSharedSync;
  //   if (lastSync != null &&
  //       now.difference(lastSync) < const Duration(seconds: 5)) {
  //     _automaticSharedSyncTimer ??= Timer(
  //       const Duration(seconds: 5),
  //       _runAutomaticSharedSync,
  //     );
  //     return;
  //   }

  //   unawaited(_runAutomaticSharedSync());
  // }

  // Nueva funcion
  void _onSharedListSnapshot(DocumentSnapshot<Map<String, dynamic>> snapshot) {
    if (_isOfflineMode) return;

    final listId = snapshot.id;

    // Si el documento ya no existe en Firestore, significa que el propietario eliminó la lista
    if (!snapshot.exists || snapshot.data() == null) {
      unawaited(_handleSharedListDeletedByOwner(listId));
      return;
    }

    _pendingSharedSnapshots[listId] = snapshot.data()!;

    final now = DateTime.now();
    final lastSync = _lastAutomaticSharedSync;
    if (lastSync != null && now.difference(lastSync) < const Duration(seconds: 10)) {
      _automaticSharedSyncTimer ??= Timer(const Duration(seconds: 10), _runAutomaticSharedSync);
      return;
    }

    unawaited(_runAutomaticSharedSync());
  }

  /// Maneja la eliminación remota de una lista compartida cuando el propietario la elimina
  Future<void> _handleSharedListDeletedByOwner(String listId) async {
    // 1. Cancelar el listener de esta lista
    final subscription = _sharedListSubscriptions.remove(listId);
    if (subscription != null) {
      await subscription.cancel();
    }
    _pendingSharedSnapshots.remove(listId);

    // 2. Buscar el nombre local de la lista
    String? listName;
    for (final entry in _sharedListIds.entries) {
      if (entry.value == listId) {
        listName = entry.key;
        break;
      }
    }

    if (listName == null) return;

    // 3. Limpiar referencias locales
    _shoppingLists.remove(listName);
    _listCategories.remove(listName);
    _sharedListIds.remove(listName);
    _sharedListOwners.remove(listName);
    _sharedListMembers.remove(listId);
    _untrackList(listName);
    _deletedSharedProducts.remove(listId);
    _listUpdatedAt.remove(listName);
    _listIds.remove(listName);

    if (_selectedListName == listName) {
      _selectedListName = orderedListNames.isNotEmpty ? orderedListNames.first : '';
    }

    notifyListeners();

    // 4. Guardar cambios en Hive
    await _persistHiveCache();
  }

  Future<void> _runAutomaticSharedSync() async {
    _automaticSharedSyncTimer = null;
    if (_automaticSharedSyncInProgress || _isOfflineMode) return;

    final now = DateTime.now();
    final lastSync = _lastAutomaticSharedSync;
    if (lastSync != null && now.difference(lastSync) < const Duration(seconds: 10)) {
      _automaticSharedSyncTimer = Timer(const Duration(seconds: 10), _runAutomaticSharedSync);
      return;
    }

    _automaticSharedSyncInProgress = true;
    _lastAutomaticSharedSync = now;
    try {
      final snapshots = Map<String, Map<String, dynamic>>.from(_pendingSharedSnapshots);
      _pendingSharedSnapshots.clear();
      for (final entry in snapshots.entries) {
        _applySharedListSnapshot(entry.key, entry.value);
      }
      await _persistHiveCache();
      notifyListeners();
    } finally {
      _automaticSharedSyncInProgress = false;
    }
  }

  void _applySharedListSnapshot(String listId, Map<String, dynamic> data) {
    final cloudName = (data['name'] ?? listId).toString();
    String? localName;
    for (final entry in _sharedListIds.entries) {
      if (entry.value == listId) {
        localName = entry.key;
        break;
      }
    }
    final name = localName ?? sharedListDisplayName(cloudName, _shoppingLists.keys);
    final cloudActive = _productsFromFirestore(name, data['active']);
    final cloudFrequent = _productsFromFirestore(name, data['frequent']);
    final deletedProducts = _deletedProductsFromFirestore(data['deletedProductTimestamps']);
    final knownDeletedProducts = <String, DateTime>{...?_deletedSharedProducts[listId]};
    for (final entry in deletedProducts.entries) {
      final current = knownDeletedProducts[entry.key];
      if (current == null || entry.value.isAfter(current)) {
        knownDeletedProducts[entry.key] = entry.value;
      }
    }

    if (data['categories'] is List) {
      _listCategories[name] = List<String>.from(data['categories'] as List);
    }

    _deletedSharedProducts[listId] = knownDeletedProducts;
    _sharedListIds[name] = listId;
    _sharedListOwners[name] = (data['ownerUid'] ?? '').toString();
    _sharedListMembers[listId] = (data['memberUids'] as List<dynamic>? ?? const []).whereType<String>().toSet();
    _trackList(name, canonicalName: cloudName);
    final localList = _shoppingLists[name] ?? {'active': <Product>[], 'frequent': <Product>[]};
    _shoppingLists[name] = _mergeSharedListProducts(localList, {
      'active': cloudActive,
      'frequent': cloudFrequent,
    }, knownDeletedProducts);
    final updatedAt = data['updatedAt'];
    if (updatedAt is Timestamp) {
      _listUpdatedAt[name] = updatedAt.toDate();
    }
  }

  List<Product> _productsFromFirestore(String listName, dynamic rawProducts) {
    if (rawProducts is! List) return <Product>[];
    final result = <Product>[];
    for (var i = 0; i < rawProducts.length; i++) {
      final item = rawProducts[i];
      if (item is Map) {
        final Map<String, dynamic> map = item.map((k, v) => MapEntry(k.toString(), v));
        result.add(Product.fromMap('${listName}_$i', map));
      }
    }
    return result;
  }

  Map<String, DateTime> _deletedProductsFromFirestore(dynamic rawDeletes) {
    if (rawDeletes is! Map) return <String, DateTime>{};

    final result = <String, DateTime>{};
    for (final entry in rawDeletes.entries) {
      final value = entry.value;
      DateTime? deletedAt;
      if (value is Timestamp) {
        deletedAt = value.toDate();
      } else if (value is DateTime) {
        deletedAt = value;
      }
      if (entry.key is String && deletedAt != null) {
        result[entry.key as String] = deletedAt;
      }
    }
    return result;
  }

  static Map<String, List<Product>> _mergeSharedListProducts(
    Map<String, List<Product>> local,
    Map<String, List<Product>> cloud,
    Map<String, DateTime> deletedProducts,
  ) {
    final productsByKey = <String, Product>{};
    final categoryByKey = <String, String>{};

    void addProducts(List<Product> products, String category) {
      for (final product in products) {
        final key = product.id.isNotEmpty ? 'id:${product.id}' : 'name:${product.name.trim().toLowerCase()}';
        final existing = productsByKey[key];
        final shouldReplace =
            existing == null ||
            product.modifiedAt.isAfter(existing.modifiedAt) ||
            (product.modifiedAt.isAtSameMomentAs(existing.modifiedAt) && product.frequency >= existing.frequency);
        if (shouldReplace) {
          productsByKey[key] = product;
          categoryByKey[key] = category;
        }
      }
    }

    addProducts(cloud['active'] ?? <Product>[], 'active');
    addProducts(cloud['frequent'] ?? <Product>[], 'frequent');
    addProducts(local['active'] ?? <Product>[], 'active');
    addProducts(local['frequent'] ?? <Product>[], 'frequent');

    bool wasDeleted(Product product) {
      final deletedAt = deletedProducts[product.id];
      return deletedAt != null && !product.lastAdded.isAfter(deletedAt);
    }

    return {
      'active':
          productsByKey.entries
              .where((entry) => categoryByKey[entry.key] == 'active')
              .map((entry) => entry.value)
              .where((product) => !wasDeleted(product))
              .toList()
            ..sort((a, b) => b.lastAdded.compareTo(a.lastAdded)),
      'frequent':
          productsByKey.entries
              .where((entry) => categoryByKey[entry.key] == 'frequent')
              .map((entry) => entry.value)
              .where((product) => !wasDeleted(product))
              .toList()
            ..sort((a, b) => b.lastAdded.compareTo(a.lastAdded)),
    };
  }

  Future<void> switchUserEnvironment({required bool isOffline}) async {
    _persistenceRevision++;
    _pendingFirestoreTimer?.cancel();
    _pendingFirestoreTimer = null;
    await _pendingFullSave;
    await _pendingCloudSave;
    await _pendingHiveWrite;
    await _cancelSharedListListeners();
    _pendingSharedSnapshots.clear();
    _isOfflineMode = isOffline;
    _setSyncStatus(isOffline ? ShoppingSyncStatus.offline : ShoppingSyncStatus.syncing);
    _currentBoxName = isOffline ? _guestBoxName : _onlineCacheBoxName;

    if (!isOffline && Hive.isBoxOpen(_onlineCacheBoxName)) {
      final cacheBox = Hive.box(_onlineCacheBoxName);
      await cacheBox.clear();
    }

    _shoppingLists.clear();
    _listCategories.clear();
    _listUpdatedAt.clear();
    _sharedListIds.clear();
    _sharedListOwners.clear();
    _sharedListMembers.clear();
    _canonicalListNames.clear();
    _listCreatedAt.clear();
    _listOrder.clear();
    _hasManualListOrder = false;
    _deletedSharedProducts.clear();
    _listIds.clear();
    _deletedLists.clear();
    _selectedListName = '';

    await init(isOffline: isOffline);

    if (!isOffline && _currentUid != null) {
      await _loadListsFromFirestore(_currentUid!);
    }
  }

  Future<void> _ensureInitialized() async {
    if (_box == null || !_box!.isOpen) {
      await init(isOffline: _isOfflineMode);
    }
  }

  Future<void> saveToStorage({bool mergeCloud = true}) {
    _persistenceRevision++;
    _pendingFirestoreTimer?.cancel();
    _pendingFirestoreTimer = null;

    // En serie: un guardado en segundo plano no debe solaparse con la sincronización siguiente.
    final save = _pendingFullSave.then((_) => _performSave(mergeCloud: mergeCloud));
    _pendingFullSave = save.catchError((Object _) {});
    return save;
  }

  Future<void> _performSave({required bool mergeCloud}) async {
    await _pendingCloudSave;
    await _pendingHiveWrite;
    await _ensureInitialized();

    if (!_isOfflineMode && _currentUid != null && _currentUid!.isNotEmpty) {
      _setSyncStatus(ShoppingSyncStatus.syncing);
    }

    try {
      if (mergeCloud && !_isOfflineMode && _currentUid != null && _currentUid!.isNotEmpty) {
        final cloudListsWithCategories = await _userRepository.getShoppingListsWithCategories(_currentUid!);

        final cloudLists = cloudListsWithCategories.map(
          (key, value) => MapEntry(key, {
            'active': value['active'] as List<Product>,
            'frequent': value['frequent'] as List<Product>,
          }),
        );
        final sharedLists = await _userRepository.getSharedShoppingLists(_currentUid!);
        final sharedListsByName = <String, MapEntry<String, Map<String, dynamic>>>{
          for (final entry in sharedLists.entries) (entry.value['name'] ?? entry.key).toString(): entry,
        };
        final ownSharedListsByName = Map.fromEntries(
          sharedListsByName.entries.where((entry) => (entry.value.value['ownerUid'] ?? '').toString() == _currentUid),
        );
        final legacyCopiesBySharedId = <String, Map<String, List<Product>>>{};
        final legacyCategoriesBySharedId = <String, List<String>>{};

        for (final entry in cloudListsWithCategories.entries) {
          final cats = entry.value['categories'] as List<String>;
          if (cats.isNotEmpty) {
            _listCategories[entry.key] = cats;
          }
          final createdAt = entry.value['createdAt'];
          if (createdAt is DateTime) {
            _listCreatedAt[entry.key] = createdAt;
          }
        }

        final cloudTs = await _userRepository.getShoppingListTimestamps(_currentUid!);
        final cloudListIds = await _userRepository.getShoppingListIds(_currentUid!);
        final cloudDeletedLists = await _userRepository.getDeletedShoppingListTimestamps(_currentUid!);

        final deletedLists = <String, DateTime>{...cloudDeletedLists};
        for (final entry in _deletedLists.entries) {
          final existing = deletedLists[entry.key];
          if (existing == null || entry.value.isAfter(existing)) {
            deletedLists[entry.key] = entry.value;
          }
        }

        final localPersonalLists = Map<String, Map<String, List<Product>>>.fromEntries(
          _shoppingLists.entries.where((entry) => !isSharedList(entry.key)),
        );
        final localPersonalUpdatedAt = Map<String, DateTime>.fromEntries(
          _listUpdatedAt.entries.where((entry) => localPersonalLists.containsKey(entry.key)),
        );
        final localPersonalListIds = Map<String, String>.fromEntries(
          _listIds.entries.where((entry) => localPersonalLists.containsKey(entry.key)),
        );

        final mergedPersonal = mergeShoppingListsForSync(
          localPersonalLists,
          cloudLists,
          localUpdatedAt: localPersonalUpdatedAt,
          cloudUpdatedAt: cloudTs,
          localListIds: localPersonalListIds,
          cloudListIds: cloudListIds,
          deletedLists: deletedLists,
        );

        if (mergedPersonal.isNotEmpty) {
          final localNameByListId = <String, String>{for (final entry in _listIds.entries) entry.value: entry.key};
          final personalEntries = mergedPersonal.entries.toList();
          if (personalEntries.every((entry) => _listCreatedAt.containsKey(entry.key))) {
            personalEntries.sort((a, b) => _listCreatedAt[a.key]!.compareTo(_listCreatedAt[b.key]!));
          }

          for (final entry in personalEntries) {
            final canonicalName = entry.key;
            final listId = cloudListIds[canonicalName] ?? _listIds[canonicalName];

            final localCanonicalName = _canonicalListNames[canonicalName] ?? canonicalName;
            MapEntry<String, Map<String, dynamic>>? legacySharedMatch;
            for (final sharedEntry in ownSharedListsByName.entries) {
              final sharedName = sharedEntry.key;
              final hasGeneratedName = _isCanonicalOrGeneratedListName(localCanonicalName, sharedName);
              if (!hasGeneratedName) continue;

              final sharedProducts = <String, List<Product>>{
                'active': _productsFromFirestore(sharedName, sharedEntry.value.value['active']),
                'frequent': _productsFromFirestore(sharedName, sharedEntry.value.value['frequent']),
              };
              if (_hasSameProductIdentity(entry.value, sharedProducts) ||
                  _hasIdenticalProductData(entry.value, sharedProducts)) {
                legacySharedMatch = sharedEntry.value;
                break;
              }
            }

            legacySharedMatch ??= _findIdenticalExternalSharedCopy(
              localName: localCanonicalName,
              localProducts: entry.value,
              sharedListsByName: sharedListsByName,
              currentUid: _currentUid!,
            );

            if (legacySharedMatch != null) {
              final sharedId = legacySharedMatch.key;
              final sharedName = (legacySharedMatch.value['name'] ?? sharedId).toString();
              final currentSharedProducts = <String, List<Product>>{
                'active': _productsFromFirestore(sharedName, legacySharedMatch.value['active']),
                'frequent': _productsFromFirestore(sharedName, legacySharedMatch.value['frequent']),
              };
              if (!_hasIdenticalProductData(entry.value, currentSharedProducts)) {
                legacyCopiesBySharedId[sharedId] = entry.value;
              }
              final categories = _listCategories[canonicalName];
              if (categories != null) {
                legacyCategoriesBySharedId[sharedId] = categories;
              }

              final staleLocalName = listId == null ? canonicalName : localNameByListId[listId] ?? canonicalName;
              if (!isSharedList(staleLocalName)) {
                _shoppingLists.remove(staleLocalName);
                _listCategories.remove(staleLocalName);
                _listUpdatedAt.remove(staleLocalName);
                _listCreatedAt.remove(staleLocalName);
                _canonicalListNames.remove(staleLocalName);
                _listOrder.remove(staleLocalName);
                if (_selectedListName == staleLocalName) {
                  _selectedListName = '';
                }
              }
              if (listId != null) {
                _listIds.removeWhere((_, existingId) => existingId == listId);
              }
              continue;
            }

            if (listId != null && sharedLists.containsKey(listId)) {
              final staleLocalName = localNameByListId[listId];
              if (staleLocalName != null && !isSharedList(staleLocalName)) {
                _shoppingLists.remove(staleLocalName);
                _listCategories.remove(staleLocalName);
                _listUpdatedAt.remove(staleLocalName);
                _listCreatedAt.remove(staleLocalName);
                _canonicalListNames.remove(staleLocalName);
                _listOrder.remove(staleLocalName);
                if (_selectedListName == staleLocalName) {
                  _selectedListName = '';
                }
              }
              _listIds.removeWhere((_, existingId) => existingId == listId);
              continue;
            }

            var localName = listId == null ? canonicalName : localNameByListId[listId] ?? canonicalName;

            final occupiedByOtherList =
                _shoppingLists.containsKey(localName) &&
                (isSharedList(localName) || (listId != null && _listIds[localName] != listId));
            if (occupiedByOtherList) {
              localName = _getUniqueListName(localName);
            }

            _shoppingLists[localName] = entry.value;
            if (listId != null) _listIds[localName] = listId;
            final createdAt = _listCreatedAt[canonicalName];
            if (createdAt != null) _listCreatedAt[localName] = createdAt;
            _trackList(localName, canonicalName: canonicalName);
          }
        }

        final localNameByListId = <String, String>{for (final entry in _sharedListIds.entries) entry.value: entry.key};
        final acceptedSharedAt = sharedLists.isEmpty
            ? <String, DateTime>{}
            : await _userRepository.getAcceptedShareInvitationTimestamps(_currentUid!);
        final orderedSharedEntries = sharedLists.entries.toList();
        if (orderedSharedEntries.every((entry) => acceptedSharedAt.containsKey(entry.key))) {
          orderedSharedEntries.sort((a, b) => acceptedSharedAt[a.key]!.compareTo(acceptedSharedAt[b.key]!));
        }

        for (final sharedEntry in orderedSharedEntries) {
          final data = sharedEntry.value;
          final listId = sharedEntry.key;
          final cloudName = (data['name'] ?? listId).toString();
          final ownerUid = (data['ownerUid'] ?? '').toString();

          final cloudUpdatedAt = (data['updatedAt'] is Timestamp)
              ? (data['updatedAt'] as Timestamp).toDate()
              : DateTime.fromMillisecondsSinceEpoch(0);

          final localName = localNameByListId[listId];
          final localNameTs = localName != null
              ? (_listUpdatedAt[localName] ?? DateTime.fromMillisecondsSinceEpoch(0))
              : DateTime.fromMillisecondsSinceEpoch(0);

          var name = localName != null && localNameTs.isAfter(cloudUpdatedAt) ? localName : cloudName;
          if (_shoppingLists.containsKey(name) && _sharedListIds[name] != listId) {
            if (!isSharedList(name)) {
              final personalName = _getUniqueListName('$name (personal)');
              _moveLocalListKey(name, personalName);
            } else {
              final otherNames = _shoppingLists.keys.where((existingName) => existingName != localName);
              name = sharedListDisplayName(name, otherNames);
            }
          }

          if (localName != null && localName != name) {
            _shoppingLists.remove(localName);
            final cats = _listCategories.remove(localName);
            if (cats != null) _listCategories[name] = cats;
            _moveCategoryColors(localName, name);
            _sharedListIds.remove(localName);
            _sharedListOwners.remove(localName);
            _sharedListMembers.remove(listId);
            _listUpdatedAt.remove(localName);
            _replaceOrderedListName(localName, name);
            _canonicalListNames.remove(localName);
          }

          if (data['categories'] is List) {
            _listCategories[name] = List<String>.from(data['categories'] as List);
          }
          final legacyCategories = legacyCategoriesBySharedId.remove(listId);
          if (legacyCategories != null) {
            final categories = _listCategories.putIfAbsent(name, () => ['Genérico']);
            for (final category in legacyCategories) {
              if (category != 'Genérico' && !categories.contains(category)) {
                final genericIndex = categories.indexOf('Genérico');
                if (genericIndex < 0) {
                  categories.add(category);
                } else {
                  categories.insert(genericIndex, category);
                }
              }
            }
          }

          _sharedListIds[name] = listId;
          _sharedListOwners[name] = ownerUid;
          _sharedListMembers[listId] = (data['memberUids'] as List<dynamic>? ?? const []).whereType<String>().toSet();
          final sharedCreatedAt = data['createdAt'];
          _listCreatedAt[name] =
              acceptedSharedAt[listId] ??
              (sharedCreatedAt is Timestamp ? sharedCreatedAt.toDate() : null) ??
              _listCreatedAt[name] ??
              DateTime.now();
          _trackList(name, canonicalName: cloudName);

          final cloudActive = _productsFromFirestore(name, data['active']);
          final cloudFrequent = _productsFromFirestore(name, data['frequent']);
          final mergedDeletedProducts = <String, DateTime>{...?_deletedSharedProducts[listId]};
          for (final entry in _deletedProductsFromFirestore(data['deletedProductTimestamps']).entries) {
            final current = mergedDeletedProducts[entry.key];
            if (current == null || entry.value.isAfter(current)) {
              mergedDeletedProducts[entry.key] = entry.value;
            }
          }
          _deletedSharedProducts[listId] = mergedDeletedProducts;

          final localList = _shoppingLists[name] ?? {'active': <Product>[], 'frequent': <Product>[]};
          final legacyCopy = legacyCopiesBySharedId.remove(listId);
          final localWithLegacy = legacyCopy == null
              ? localList
              : <String, List<Product>>{
                  'active': [...?localList['active'], ...?legacyCopy['active']],
                  'frequent': [...?localList['frequent'], ...?legacyCopy['frequent']],
                };
          final localTs = _listUpdatedAt[name] ?? DateTime.fromMillisecondsSinceEpoch(0);

          _shoppingLists[name] = _mergeSharedListProducts(localWithLegacy, {
            'active': cloudActive,
            'frequent': cloudFrequent,
          }, mergedDeletedProducts);
          _listUpdatedAt[name] = cloudUpdatedAt.isAfter(localTs) ? cloudUpdatedAt : localTs;
        }
      }

      await _persistHiveCache();

      if (!_isOfflineMode && _currentUid != null && _currentUid!.isNotEmpty) {
        for (final entry in _shoppingLists.entries) {
          _listUpdatedAt[entry.key] = _listUpdatedAt[entry.key] ?? DateTime.now();
          if (!isSharedList(entry.key)) {
            _listIds[entry.key] =
                _listIds[entry.key] ?? 'list_${DateTime.now().millisecondsSinceEpoch}_${entry.key.hashCode}';
          }
        }

        await _saveListsToFirestore(_currentUid!);
        _setSyncStatus(ShoppingSyncStatus.synced, syncedAt: DateTime.now());
      } else if (_isOfflineMode) {
        _setSyncStatus(ShoppingSyncStatus.offline);
      }
    } catch (error) {
      if (!_isOfflineMode) {
        _setSyncStatus(ShoppingSyncStatus.error, errorCode: error is FirebaseException ? error.code : null);
      }
    }
  }

  Future<void> resetGuestData() async {
    if (Hive.isBoxOpen(_guestBoxName)) {
      final guestBox = Hive.box(_guestBoxName);
      await guestBox.clear();
    }

    _shoppingLists.clear();
    _listCategories.clear();
    _listIds.clear();
    _deletedLists.clear();
    _canonicalListNames.clear();
    _listCreatedAt.clear();
    _listOrder.clear();
    _hasManualListOrder = false;
    _sharedListMembers.clear();
    _selectedListName = '';

    notifyListeners();
  }

  Future<void> clearLocalShoppingCache() async {
    _persistenceRevision++;
    _pendingFirestoreTimer?.cancel();
    _pendingFirestoreTimer = null;
    await _pendingFullSave;
    await _pendingCloudSave;
    await _pendingHiveWrite;

    _shoppingLists.clear();
    _listCategories.clear();
    _sharedListIds.clear();
    _sharedListOwners.clear();
    _sharedListMembers.clear();
    _canonicalListNames.clear();
    _listCreatedAt.clear();
    _listOrder.clear();
    _hasManualListOrder = false;
    _deletedSharedProducts.clear();
    _listIds.clear();
    _listUpdatedAt.clear();
    _deletedLists.clear();
    _selectedListName = '';

    if (Hive.isBoxOpen(_onlineCacheBoxName)) {
      await Hive.box(_onlineCacheBoxName).clear();
    }

    notifyListeners();
  }

  // ---------------------------------------------- ][ GESTIÓN DE LISTAS Y PRODUCTOS ][ ---------------------------------------------- //

  String get selectedListName => _selectedListName;

  List<String> get orderedListNames {
    final names = _listOrder.where(_shoppingLists.containsKey).toList(growable: true);
    for (final name in _shoppingLists.keys) {
      if (!names.contains(name)) names.add(name);
    }
    return List.unmodifiable(names);
  }

  Map<String, Map<String, List<Product>>> get shoppingLists => _shoppingLists;

  Map<String, List<Product>>? getListAdd(String listName) {
    final listMap = _shoppingLists[listName];
    if (listMap == null) return null;

    return listMap;
  }

  static String sharedListDisplayName(String canonicalName, Iterable<String> existingNames) {
    final names = existingNames.toSet();
    if (!names.contains(canonicalName)) return canonicalName;

    var suffix = 1;
    while (true) {
      final candidate = suffix == 1 ? '$canonicalName (compartida)' : '$canonicalName (compartida $suffix)';
      if (!names.contains(candidate)) return candidate;
      suffix++;
    }
  }

  static bool _isCanonicalOrGeneratedListName(String localName, String canonicalName) {
    if (localName == canonicalName) return true;
    return _hasNumericSuffix(localName, '$canonicalName (') || _isGeneratedSharedAlias(localName, canonicalName);
  }

  static bool _hasNumericSuffix(String value, String prefix) {
    if (!value.startsWith(prefix) || !value.endsWith(')')) return false;
    final suffix = value.substring(prefix.length, value.length - 1);
    return int.tryParse(suffix) != null;
  }

  static bool _isGeneratedSharedAlias(String localName, String canonicalName) {
    final sharedAlias = '$canonicalName (compartida)';
    return localName == sharedAlias ||
        _hasNumericSuffix(localName, '$sharedAlias (') ||
        _hasNumericSuffix(localName, '$canonicalName (compartida ');
  }

  static bool _hasSameProductIdentity(Map<String, List<Product>> local, Map<String, List<Product>> shared) {
    final localProducts = [...?local['active'], ...?local['frequent']];
    final sharedProducts = [...?shared['active'], ...?shared['frequent']];
    if (localProducts.isEmpty || sharedProducts.isEmpty) return false;

    final localIds = localProducts.map((product) => product.id).toSet();
    final sharedIds = sharedProducts.map((product) => product.id).toSet();
    return localIds.every((id) => id.isNotEmpty) &&
        sharedIds.every((id) => id.isNotEmpty) &&
        localIds.length == sharedIds.length &&
        localIds.containsAll(sharedIds);
  }

  MapEntry<String, Map<String, dynamic>>? _findIdenticalExternalSharedCopy({
    required String localName,
    required Map<String, List<Product>> localProducts,
    required Map<String, MapEntry<String, Map<String, dynamic>>> sharedListsByName,
    required String currentUid,
  }) {
    for (final entry in sharedListsByName.entries) {
      if ((entry.value.value['ownerUid'] ?? '').toString() == currentUid ||
          localName == entry.key ||
          !_isCanonicalOrGeneratedListName(localName, entry.key)) {
        continue;
      }

      final sharedProducts = <String, List<Product>>{
        'active': _productsFromFirestore(entry.key, entry.value.value['active']),
        'frequent': _productsFromFirestore(entry.key, entry.value.value['frequent']),
      };
      if (_hasIdenticalProductData(localProducts, sharedProducts)) {
        return entry.value;
      }
      if (_isGeneratedSharedAlias(localName, entry.key) && _haveNoProducts(localProducts)) {
        return entry.value;
      }
    }
    return null;
  }

  static bool _hasIdenticalProductData(Map<String, List<Product>> local, Map<String, List<Product>> shared) {
    bool sameCategory(String category) {
      final localProducts = local[category] ?? <Product>[];
      final sharedProducts = shared[category] ?? <Product>[];
      if (localProducts.isEmpty && sharedProducts.isEmpty) return true;
      if (localProducts.length != sharedProducts.length) {
        return false;
      }

      final sharedByName = {for (final product in sharedProducts) product.name.trim().toLowerCase(): product};
      if (sharedByName.length != sharedProducts.length) return false;
      for (final product in localProducts) {
        final other = sharedByName[product.name.trim().toLowerCase()];
        if (other == null ||
            product.frequency != other.frequency ||
            product.amount != other.amount ||
            (product.price ?? 0) != (other.price ?? 0) ||
            (product.pricePerKilo ?? 0) != (other.pricePerKilo ?? 0) ||
            (product.imageUrl ?? '').trim() != (other.imageUrl ?? '').trim() ||
            product.category != other.category ||
            product.categoryShared != other.categoryShared ||
            (product.icon ?? '').trim() != (other.icon ?? '').trim()) {
          return false;
        }
      }
      return true;
    }

    return sameCategory('active') &&
        sameCategory('frequent') &&
        ((local['active']?.isNotEmpty ?? false) || (local['frequent']?.isNotEmpty ?? false));
  }

  static bool _haveNoProducts(Map<String, List<Product>> list) =>
      (list['active']?.isEmpty ?? true) && (list['frequent']?.isEmpty ?? true);

  void reorderLists(int oldIndex, int newIndex) {
    final names = orderedListNames.toList();
    if (oldIndex < 0 || oldIndex >= names.length) return;
    if (newIndex < 0 || newIndex >= names.length) return;

    final name = names.removeAt(oldIndex);
    names.insert(newIndex, name);
    _listOrder
      ..clear()
      ..addAll(names);
    _hasManualListOrder = true;
    notifyListeners();
    _persistState();
  }

  void _ensureListOrder() {
    _listOrder.removeWhere((name) => !_shoppingLists.containsKey(name));
    for (final name in _shoppingLists.keys) {
      if (!_listOrder.contains(name)) _listOrder.add(name);
    }
  }

  void _trackList(String name, {String? canonicalName}) {
    _canonicalListNames[name] = canonicalName ?? name;
    _listCreatedAt.putIfAbsent(name, DateTime.now);
    if (_listOrder.contains(name)) return;

    if (_hasManualListOrder) {
      _listOrder.add(name);
      return;
    }

    final createdAt = _listCreatedAt[name]!;
    final insertAt = _listOrder.indexWhere((existingName) {
      final existingCreatedAt = _listCreatedAt[existingName];
      return existingCreatedAt == null || existingCreatedAt.isAfter(createdAt);
    });
    if (insertAt < 0) {
      _listOrder.add(name);
    } else {
      _listOrder.insert(insertAt, name);
    }
  }

  void _untrackList(String name) {
    _canonicalListNames.remove(name);
    _listCreatedAt.remove(name);
    _listOrder.remove(name);
  }

  void _replaceOrderedListName(String oldName, String newName) {
    final index = _listOrder.indexOf(oldName);
    _listOrder.remove(oldName);
    if (index < 0) {
      if (!_listOrder.contains(newName)) _listOrder.add(newName);
    } else {
      _listOrder.insert(index.clamp(0, _listOrder.length), newName);
    }
    final createdAt = _listCreatedAt.remove(oldName);
    if (createdAt != null) _listCreatedAt[newName] = createdAt;
  }

  List<Product> activeProductsForList(String listName) {
    final products = getListAdd(listName)?['active'] ?? <Product>[];
    final categories = _listCategories[listName] ?? const ['Genérico'];
    return _sortProducts(products, sortOptionForList(listName), categories, isShared: isSharedList(listName));
  }

  static List<Product> _sortProducts(
    List<Product> products,
    ProductSortOption option,
    List<String> listCategories, {
    bool isShared = false,
  }) {
    final sorted = List<Product>.from(products);

    switch (option) {
      case ProductSortOption.dateDesc:
        sorted.sort((a, b) => b.lastAdded.compareTo(a.lastAdded));
        break;
      case ProductSortOption.alphabetical:
        sorted.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        break;
      case ProductSortOption.category:
        sorted.sort((a, b) {
          final catA = a.getCategory(isShared: isShared).trim();
          final catB = b.getCategory(isShared: isShared).trim();

          if (catA == 'Genérico' && catB != 'Genérico') return 1;
          if (catA != 'Genérico' && catB == 'Genérico') return -1;
          if (catA == 'Genérico' && catB == 'Genérico') {
            return b.lastAdded.compareTo(a.lastAdded);
          }

          int indexA = listCategories.indexOf(catA);
          int indexB = listCategories.indexOf(catB);

          if (indexA == -1) indexA = 999;
          if (indexB == -1) indexB = 999;

          final categoryCompare = indexA.compareTo(indexB);
          if (categoryCompare != 0) return categoryCompare;

          return b.lastAdded.compareTo(a.lastAdded);
        });
        break;

      case ProductSortOption.categoryAlphabetical:
        sorted.sort((a, b) {
          final catA = a.getCategory(isShared: isShared).trim();
          final catB = b.getCategory(isShared: isShared).trim();

          if (catA == 'Genérico' && catB != 'Genérico') return 1;
          if (catA != 'Genérico' && catB == 'Genérico') return -1;
          if (catA == 'Genérico' && catB == 'Genérico') {
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }

          int indexA = listCategories.indexOf(catA);
          int indexB = listCategories.indexOf(catB);

          if (indexA == -1) indexA = 999;
          if (indexB == -1) indexB = 999;

          final categoryCompare = indexA.compareTo(indexB);
          if (categoryCompare != 0) return categoryCompare;

          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        break;
    }

    return sorted;
  }

  List<Product> frequentProductsForList(String listName) {
    final products = getListAdd(listName)?['frequent'] ?? <Product>[];
    final sorted = List<Product>.from(products);

    final sortOption = frequentSortOptionForList(listName);
    switch (sortOption) {
      case FrequentSortOption.frequency:
        sorted.sort((a, b) => b.frequency.compareTo(a.frequency));
        break;
      case FrequentSortOption.date:
        sorted.sort((a, b) => b.lastAdded.compareTo(a.lastAdded));
        break;
    }

    return sorted;
  }

  // -------------------------------------------- ][ Gestión de Categorías de Lista ][ -------------------------------------------- //

  Future<void> loadCategories() async {
    try {
      final box = await Hive.openBox('settings');
      final stored = box.get('custom_categories');
      if (stored is List) {
        _customCategories = stored.map((e) => e.toString()).toList();
        if (!_customCategories.contains('Genérico')) {
          _customCategories.add('Genérico');
        }
      }
    } catch (_) {
      _customCategories = ['Genérico'];
    }
  }

  Future<void> addCategory(String categoryName) async {
    final cleaned = categoryName.trim();
    if (cleaned.isEmpty) return;

    if (!_customCategories.contains(cleaned)) {
      _customCategories.add(cleaned);

      final box = await Hive.openBox('settings');
      await box.put('custom_categories', _customCategories);

      if (_selectedListName.isNotEmpty) {
        addCategoryToList(_selectedListName, cleaned);
      } else {
        notifyListeners();
      }
    }
  }

  /// Color elegido por el usuario para la categoría, o null si usa el automático.
  Color? customCategoryColor(String listName, String category) {
    final value = _categoryColorOverrides[listName]?[category];
    return value == null ? null : Color(value);
  }

  void setCategoryColor(String listName, String category, Color color) {
    if (category == 'Genérico' || listName.isEmpty || !_shoppingLists.containsKey(listName)) return;

    _categoryColorOverrides.putIfAbsent(listName, () => {})[category] = color.toARGB32();
    notifyListeners();
    _pendingHiveWrite = _pendingHiveWrite.then((_) => _persistHiveCache());
  }

  void _moveCategoryColors(String oldListName, String newListName) {
    final colors = _categoryColorOverrides.remove(oldListName);
    if (colors != null) _categoryColorOverrides[newListName] = colors;
  }

  /// Añade una categoría. Devuelve false si el nombre está vacío o ya lo usa otra categoría.
  bool addCategoryToList(String listName, String category) {
    final cleaned = category.trim();
    if (cleaned.isEmpty || listName.isEmpty) return false;

    final exists = categoriesForList(listName).any((c) => c.trim().toLowerCase() == cleaned.toLowerCase());
    if (exists) return false;

    final categories = _listCategories.putIfAbsent(listName, () => ['Genérico']);

    final genericIdx = categories.indexOf('Genérico');
    if (genericIdx != -1) {
      categories.insert(genericIdx, cleaned);
    } else {
      categories.add(cleaned);
      categories.add('Genérico');
    }

    _touchList(listName);
    notifyListeners();
    _persistState();
    return true;
  }

  void removeCategoryFromList(String listName, String category) {
    if (category == 'Genérico' || listName.isEmpty) return;

    final categories = _listCategories[listName];
    if (categories != null && categories.contains(category)) {
      categories.remove(category);
      _categoryColorOverrides[listName]?.remove(category);

      final isShared = isSharedList(listName);
      final list = _shoppingLists[listName];
      if (list != null) {
        for (final group in ['active', 'frequent']) {
          final products = list[group];
          if (products != null) {
            for (var i = 0; i < products.length; i++) {
              final prod = products[i];
              if (prod.getCategory(isShared: isShared) == category) {
                products[i] = isShared
                    ? prod.copyWith(categoryShared: 'Genérico')
                    : prod.copyWith(category: 'Genérico');
              }
            }
          }
        }
      }

      _touchList(listName);
      notifyListeners();
      _persistState();
    }
  }

  /// Renombra una categoría. Devuelve false si el nuevo nombre ya lo usa otra categoría.
  bool renameCategoryInList(String listName, String oldName, String newName) {
    final cleaned = newName.trim();
    if (oldName == 'Genérico' || listName.isEmpty || cleaned.isEmpty) {
      return false;
    }
    if (cleaned == oldName) return true;

    final existing = categoriesForList(listName);
    final taken = existing.any((c) => c != oldName && c.trim().toLowerCase() == cleaned.toLowerCase());
    if (taken) return false;

    final categories = _listCategories.putIfAbsent(listName, () => ['Genérico']);
    final index = categories.indexOf(oldName);
    if (index >= 0) {
      categories[index] = cleaned;
    } else {
      final genericIdx = categories.indexOf('Genérico');
      categories.insert(genericIdx < 0 ? categories.length : genericIdx, cleaned);
    }

    final colors = _categoryColorOverrides[listName];
    final customColor = colors?.remove(oldName);
    if (customColor != null) colors![cleaned] = customColor;

    final isShared = isSharedList(listName);
    final now = DateTime.now();
    final list = _shoppingLists[listName];
    if (list != null) {
      for (final group in ['active', 'frequent']) {
        final products = list[group];
        if (products == null) continue;
        for (var i = 0; i < products.length; i++) {
          final prod = products[i];
          if (prod.getCategory(isShared: isShared) != oldName) continue;
          products[i] = isShared
              ? prod.copyWith(categoryShared: cleaned, updatedAt: now)
              : prod.copyWith(category: cleaned, updatedAt: now);
        }
      }
    }

    _touchList(listName);
    notifyListeners();
    _persistState();
    return true;
  }

  void reorderCategoriesForList(String listName, int oldIndex, int newIndex) {
    if (listName.isEmpty) return;

    final categories = _listCategories[listName];
    if (categories == null || categories.length <= 1) return;

    categories.removeWhere((c) => c == 'Genérico');

    if (oldIndex < newIndex) {
      newIndex -= 1;
    }

    final maxIndex = categories.length;
    final finalOldIndex = oldIndex.clamp(0, maxIndex - 1);
    final finalNewIndex = newIndex.clamp(0, maxIndex);

    final item = categories.removeAt(finalOldIndex);
    categories.insert(finalNewIndex, item);

    categories.add('Genérico');

    _touchList(listName);
    notifyListeners();
    _persistState();
  }

  // -------------------------------------------- ][ Selección/gestión de Listas ][ -------------------------------------------- //

  void selectList(String listName) {
    if (!_shoppingLists.containsKey(listName)) {
      return;
    }

    _selectedListName = listName;
    notifyListeners();
    _persistState();
  }

  void createList({String? name}) {
    final cleanedName = name?.trim() ?? '';
    final String finalName;

    if (cleanedName.isEmpty) {
      finalName = 'Lista ${_shoppingLists.length + 1}';
    } else {
      finalName = cleanedName;
    }

    final String uniqueName = _getUniqueListName(finalName);
    _shoppingLists[uniqueName] = <String, List<Product>>{'active': <Product>[], 'frequent': <Product>[]};
    _listCategories[uniqueName] = ['Genérico'];
    _listIds[uniqueName] =
        _listIds[uniqueName] ?? 'list_${DateTime.now().millisecondsSinceEpoch}_${uniqueName.hashCode}';
    _listCreatedAt[uniqueName] = DateTime.now();
    _trackList(uniqueName);
    _touchList(uniqueName);

    _selectedListName = uniqueName;
    notifyListeners();
    _persistState();
  }

  void renameList(String oldName, String newName) {
    if (!canManageList(oldName)) return;
    final cleanedName = newName.trim();
    if (cleanedName.isEmpty || !_shoppingLists.containsKey(oldName)) {
      return;
    }

    if (oldName == cleanedName) {
      return;
    }

    if (_shoppingLists.containsKey(cleanedName)) {
      return;
    }

    final products = getListAdd(oldName);

    if (products == null) {
      return;
    }

    final reorderedLists = <String, Map<String, List<Product>>>{};
    var inserted = false;

    for (final entry in _shoppingLists.entries) {
      if (entry.key == oldName) {
        reorderedLists[cleanedName] = products;
        inserted = true;
        continue;
      }

      reorderedLists[entry.key] = entry.value;
    }

    if (!inserted) {
      reorderedLists[cleanedName] = products;
    }

    _shoppingLists
      ..clear()
      ..addAll(reorderedLists);

    final categories = _listCategories.remove(oldName);
    if (categories != null) {
      _listCategories[cleanedName] = categories;
    }
    _moveCategoryColors(oldName, cleanedName);

    if (_selectedListName == oldName) {
      _selectedListName = cleanedName;
    }

    _replaceOrderedListName(oldName, cleanedName);
    _canonicalListNames.remove(oldName);
    _canonicalListNames[cleanedName] = cleanedName;

    final currentId = _listIds.remove(oldName);
    if (currentId != null) {
      _listIds[cleanedName] = currentId;
    }

    final currentSharedId = _sharedListIds.remove(oldName);
    if (currentSharedId != null) {
      _sharedListIds[cleanedName] = currentSharedId;
    }

    final currentOwner = _sharedListOwners.remove(oldName);
    if (currentOwner != null) {
      _sharedListOwners[cleanedName] = currentOwner;
    }

    _touchList(cleanedName);
    _listUpdatedAt.remove(oldName);

    notifyListeners();
    _persistState();
  }

  String _getUniqueListName(String baseName) {
    if (!_shoppingLists.containsKey(baseName)) {
      return baseName;
    }

    var counter = 2;
    while (_shoppingLists.containsKey('$baseName ($counter)')) {
      counter++;
    }

    return '$baseName ($counter)';
  }

  void _moveLocalListKey(String oldName, String newName) {
    final products = _shoppingLists.remove(oldName);
    if (products == null) return;
    _shoppingLists[newName] = products;

    final categories = _listCategories.remove(oldName);
    if (categories != null) _listCategories[newName] = categories;
    _moveCategoryColors(oldName, newName);

    final listId = _listIds.remove(oldName);
    if (listId != null) _listIds[newName] = listId;

    final updatedAt = _listUpdatedAt.remove(oldName);
    if (updatedAt != null) _listUpdatedAt[newName] = updatedAt;

    final canonicalName = _canonicalListNames.remove(oldName);
    _canonicalListNames[newName] = canonicalName ?? oldName;

    final sortOption = _sortOptionForList.remove(oldName);
    if (sortOption != null) _sortOptionForList[newName] = sortOption;

    final frequentSortOption = _frequentSortOptionForList.remove(oldName);
    if (frequentSortOption != null) {
      _frequentSortOptionForList[newName] = frequentSortOption;
    }

    _replaceOrderedListName(oldName, newName);
    if (_selectedListName == oldName) _selectedListName = newName;
  }

  // -------------------------------------------- ][ Añadir/Quitar Productos ][ --------------------------------------------- //

  final Set<String> _removingProductIds = {};
  final Set<String> _fadingProductIds = {};

  bool isRemovingProduct(String productId) => _removingProductIds.contains(productId);
  bool isFadingProduct(String productId) => _fadingProductIds.contains(productId);

  /// Bloquea el producto, espera a que se cierre el editor y lo borra tras el desvanecimiento.
  Future<void> removeProductAnimated(
    String listName,
    String productId, {
    required Future<void> editorClosed,
    required Duration fade,
  }) async {
    if (!_removingProductIds.add(productId)) return;
    notifyListeners();
    await editorClosed;
    if (!_removingProductIds.contains(productId)) return;
    _fadingProductIds.add(productId);
    notifyListeners();
    await Future<void>.delayed(fade);
    _finishRemoval(listName, productId);
  }

  void _finishRemoval(String listName, String productId) {
    if (!_removingProductIds.remove(productId)) return;
    _fadingProductIds.remove(productId);
    deleteProduct(listName, productId);
  }

  void addActiveProductToList(String listName, String productName, {double? price, String? imageUrl}) {
    final cleanedName = productName.trim();
    if (cleanedName.isEmpty) return;

    // Volver a escribir un producto que se está borrando lo crea de nuevo.
    final beingRemoved = [
      ...?_shoppingLists[listName]?['active'],
      ...?_shoppingLists[listName]?['frequent'],
    ].where((p) => isRemovingProduct(p.id) && p.name.toLowerCase() == cleanedName.toLowerCase()).toList();
    for (final product in beingRemoved) {
      _finishRemoval(listName, product.id);
    }

    if (!_shoppingLists.containsKey(listName)) {
      _shoppingLists[listName] = <String, List<Product>>{'active': <Product>[], 'frequent': <Product>[]};
      _listCategories[listName] ??= ['Genérico'];
      _trackList(listName);
    }

    _shoppingLists[listName]!['active'] ??= <Product>[];
    _shoppingLists[listName]!['frequent'] ??= <Product>[];
    _touchList(listName);

    final activeList = _shoppingLists[listName]!['active']!;
    final frequentList = _shoppingLists[listName]!['frequent']!;
    final existingIndex = activeList.indexWhere((p) => p.name.toLowerCase() == cleanedName.toLowerCase());

    final frequentIndex = frequentList.indexWhere((p) => p.name.toLowerCase() == cleanedName.toLowerCase());

    if (frequentIndex >= 0 && existingIndex < 0) {
      final existing = frequentList.removeAt(frequentIndex);
      activeList.add(existing.copyWith(frequency: existing.frequency + 1, lastAdded: DateTime.now()));
      notifyListeners();
      _persistState();
      return;
    }

    if (existingIndex >= 0) {
      final existing = activeList[existingIndex];
      activeList[existingIndex] = existing.copyWith(frequency: existing.frequency + 1, lastAdded: DateTime.now());
    } else {
      final product = Product(
        id: '${listName}_active_${DateTime.now().millisecondsSinceEpoch}',
        name: cleanedName,
        frequency: 1,
        price: price,
        imageUrl: imageUrl,
        lastAdded: DateTime.now(),
      );
      activeList.add(product);
    }

    notifyListeners();
    _persistState();
  }

  void addFrequentProductToList(String listName, String productName, {double? price, String? imageUrl}) {
    final cleanedName = productName.trim();
    if (cleanedName.isEmpty) return;

    if (!_shoppingLists.containsKey(listName)) {
      _shoppingLists[listName] = <String, List<Product>>{'active': <Product>[], 'frequent': <Product>[]};
      _listCategories[listName] ??= ['Genérico'];
      _trackList(listName);
    }

    _shoppingLists[listName]!['frequent'] ??= <Product>[];
    _touchList(listName);

    final frequentList = _shoppingLists[listName]!['frequent']!;
    final existingIndex = frequentList.indexWhere((p) => p.name.toLowerCase() == cleanedName.toLowerCase());

    if (existingIndex >= 0) {
      final existing = frequentList[existingIndex];
      frequentList[existingIndex] = existing.copyWith(frequency: existing.frequency + 1, lastAdded: DateTime.now());
    } else {
      final product = Product(
        id: '${listName}_frequent_${DateTime.now().millisecondsSinceEpoch}',
        name: cleanedName,
        frequency: 1,
        price: price,
        imageUrl: imageUrl,
        lastAdded: DateTime.now(),
      );
      frequentList.add(product);
    }

    notifyListeners();
    _persistState();
  }

  void moveActiveProductToFrequent(String listName, String productId) {
    final list = _shoppingLists[listName];
    if (list == null || isRemovingProduct(productId)) return;

    final activeList = list['active'];
    final frequentList = list['frequent'] ??= <Product>[];
    if (activeList == null) return;

    final activeIndex = activeList.indexWhere((product) => product.id == productId);
    if (activeIndex < 0) return;

    final product = activeList.removeAt(activeIndex);
    frequentList.removeWhere((frequentProduct) => frequentProduct.id == product.id);
    frequentList.add(product.copyWith(lastAdded: DateTime.now()));
    _touchList(listName);
    notifyListeners();
    _persistState();
  }

  void moveFrequentProductToActive(String listName, String productId) {
    final list = _shoppingLists[listName];
    if (list == null || isRemovingProduct(productId)) return;

    final frequentList = list['frequent'];
    final activeList = list['active'] ??= <Product>[];
    if (frequentList == null) return;

    final frequentIndex = frequentList.indexWhere((product) => product.id == productId);
    if (frequentIndex < 0) return;

    final product = frequentList.removeAt(frequentIndex);
    activeList.removeWhere((activeProduct) => activeProduct.id == product.id);
    activeList.add(product.copyWith(frequency: product.frequency + 1, lastAdded: DateTime.now()));
    _touchList(listName);
    notifyListeners();
    _persistState();
  }

  void updateProduct(
    String listName,
    String productId, {
    required String name,
    required int frequency,
    required int amount,
    double? price,
    double? pricePerKilo,
    String? imageUrl,
    String? category,
    String? icon,
    bool clearPrice = false,
    bool clearPricePerKilo = false,
    bool clearImageUrl = false,
  }) {
    final list = _shoppingLists[listName];
    if (list == null) return;

    final isShared = isSharedList(listName);

    for (final categoryKey in ['active', 'frequent']) {
      final products = list[categoryKey];
      if (products == null) continue;

      final index = products.indexWhere((product) => product.id == productId);
      if (index < 0) continue;

      products[index] = products[index].copyWith(
        name: name,
        frequency: frequency,
        amount: amount,
        price: price,
        pricePerKilo: pricePerKilo,
        imageUrl: imageUrl,
        category: isShared ? null : category,
        categoryShared: isShared ? category : null,
        icon: icon,
        clearIcon: icon == null,
        clearPrice: clearPrice,
        clearPricePerKilo: clearPricePerKilo,
        clearImageUrl: clearImageUrl,
        updatedAt: DateTime.now(),
      );
      _touchList(listName);
      notifyListeners();
      _persistState();
      return;
    }
  }

  void deleteProduct(String listName, String productId) {
    final list = _shoppingLists[listName];
    if (list == null) return;

    final sharedListId = _sharedListIds[listName];
    final deletedAt = DateTime.now();
    var removed = false;
    for (final category in ['active', 'frequent']) {
      final products = list[category];
      if (products == null) continue;
      final previousLength = products.length;
      products.removeWhere((product) => product.id == productId);
      removed = products.length < previousLength || removed;
    }

    if (!removed) return;

    if (sharedListId != null) {
      final deletedProducts = _deletedSharedProducts.putIfAbsent(sharedListId, () => <String, DateTime>{});
      deletedProducts[productId] = deletedAt;
    }

    _touchList(listName);
    notifyListeners();
    _persistState();
  }

  // Antigua Funcion
  // void removeList(String listName) {
  //   final cleanedName = listName.trim();
  //   if (cleanedName.isEmpty || !_shoppingLists.containsKey(cleanedName)) {
  //     return;
  //   }

  //   if (!canManageList(cleanedName)) return;

  //   final sharedListId = _sharedListIds[cleanedName];
  //   final deletedId = _listIds[cleanedName];

  //   _shoppingLists.remove(cleanedName);
  //   _listCategories.remove(cleanedName);

  //   if (sharedListId != null && _currentUid != null) {
  //     _sharedListIds.remove(cleanedName);
  //     _sharedListOwners.remove(cleanedName);
  //     unawaited(_userRepository.deleteSharedShoppingList(sharedListId));
  //   }

  //   if (deletedId != null) {
  //     _deletedLists[deletedId] = DateTime.now();
  //     _listIds.remove(cleanedName);
  //   }

  //   if (_selectedListName == cleanedName) {
  //     _selectedListName = _shoppingLists.keys.isNotEmpty
  //         ? _shoppingLists.keys.first
  //         : '';
  //   }

  //   _listUpdatedAt.remove(cleanedName);

  //   notifyListeners();
  //   _persistState();
  // }

  // Nueva Funcion
  Future<void> removeList(String listName) async {
    final cleanedName = listName.trim();
    if (cleanedName.isEmpty || !_shoppingLists.containsKey(cleanedName)) {
      return;
    }

    if (!canManageList(cleanedName)) return;

    final sharedListId = _sharedListIds[cleanedName];
    final deletedId = _listIds[cleanedName];

    if (sharedListId != null) {
      if (_isOfflineMode || _currentUid == null) {
        throw Exception('Necesitas conexión para eliminar una lista compartida');
      }

      final subscription = _sharedListSubscriptions.remove(sharedListId);
      if (subscription != null) {
        await subscription.cancel();
      }
      _pendingSharedSnapshots.remove(sharedListId);

      try {
        await _userRepository.deleteSharedShoppingList(sharedListId);
      } catch (_) {
        await _syncSharedListListeners();
        rethrow;
      }
    }

    _shoppingLists.remove(cleanedName);
    _listCategories.remove(cleanedName);
    _untrackList(cleanedName);

    if (sharedListId != null) {
      _sharedListIds.remove(cleanedName);
      _sharedListOwners.remove(cleanedName);
      _sharedListMembers.remove(sharedListId);
      _deletedSharedProducts.remove(sharedListId);
    }

    if (deletedId != null) {
      _deletedLists[deletedId] = DateTime.now();
      _listIds.remove(cleanedName);
    }

    if (_selectedListName == cleanedName) {
      _selectedListName = orderedListNames.isNotEmpty ? orderedListNames.first : '';
    }

    _listUpdatedAt.remove(cleanedName);

    notifyListeners();
    _persistState();
  }
}
