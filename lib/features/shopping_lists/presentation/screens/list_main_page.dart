import 'dart:async';

import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:shopping_hero/core/models/product_model.dart';
import 'package:shopping_hero/core/models/product_sort_option.dart';
import 'package:shopping_hero/core/providers/session_provider.dart';
import 'package:shopping_hero/core/providers/shopping_provider.dart';
import 'package:shopping_hero/core/providers/theme_provider.dart';
import 'package:shopping_hero/features/auth/presentation/screens/config_page.dart';
import 'package:shopping_hero/features/auth/presentation/screens/notifications_page.dart';
import 'package:shopping_hero/features/auth/presentation/screens/profile_page.dart';
import 'package:shopping_hero/features/auth/presentation/screens/sharing_page.dart';
import 'package:shopping_hero/features/products/presentation/widgets/animated_product_grid.dart';
import 'package:shopping_hero/features/products/presentation/widgets/product_bubble.dart';
import 'package:shopping_hero/features/shopping_lists/presentation/screens/list_manager_page.dart';
import 'package:shopping_hero/shared/widgets/main_bottom_nav.dart';

enum _ListMainAction { notifications, settings }

class ProductSearchPanel extends StatelessWidget {
  const ProductSearchPanel({
    super.key,
    required this.listName,
    required this.focusNode,
    required this.controller,
    required this.shoppingProvider,
    required this.themeProvider,
    required this.onEdit,
  });

  final String listName;
  final FocusNode focusNode;
  final TextEditingController controller;
  final ShoppingProvider shoppingProvider;
  final ThemeProvider themeProvider;
  final ValueChanged<Product> onEdit;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([focusNode, controller, shoppingProvider]),
      builder: (context, child) {
        if (!focusNode.hasFocus) return const SizedBox.shrink();
        final query = controller.text.trim().toLowerCase();
        if (query.isEmpty) return const SizedBox.shrink();
        final results = [
          for (final product in shoppingProvider.activeProductsForList(listName))
            if (product.name.trim().toLowerCase().contains(query)) (product, ProductAdd.active),
          for (final product in shoppingProvider.frequentProductsForList(listName))
            if (product.name.trim().toLowerCase().contains(query)) (product, ProductAdd.frequent),
        ];
        final availableHeight =
            MediaQuery.sizeOf(context).height -
            MediaQuery.paddingOf(context).top -
            MediaQuery.viewInsetsOf(context).bottom -
            kToolbarHeight -
            90;
        const columns = 3;
        const rowSpacing = 8.0;
        const crossSpacing = 8.0;
        const overlap = 15.0;
        const topBorder = 15.0;
        const sideBorder = 4.0;
        const gridPadding = EdgeInsets.fromLTRB(8, 8, 8, 18);
        final rows = (results.length + columns - 1) ~/ columns;
        final categories = shoppingProvider.categoriesForList(listName);
        final isShared = shoppingProvider.isSharedList(listName);

        return TextFieldTapRegion(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final rowHeight =
                  ((constraints.maxWidth - 2 * sideBorder - gridPadding.horizontal - (columns - 1) * crossSpacing) /
                          columns)
                      .clamp(0.0, double.infinity);
              final contentHeight = rows == 0
                  ? 72.0
                  : topBorder + gridPadding.vertical + rows * rowHeight + (rows - 1) * rowSpacing - overlap;
              return SizedBox(
                height: contentHeight.clamp(0.0, availableHeight.clamp(0.0, 260.0)),
                width: double.infinity,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      bottom: -overlap,
                      child: Container(
                        decoration: BoxDecoration(
                          color: themeProvider.surface,
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(20),
                            topRight: Radius.circular(20),
                          ),
                          border: Border(
                            top: BorderSide(color: themeProvider.borderColor, width: topBorder),
                            left: BorderSide(color: themeProvider.borderColor, width: sideBorder),
                            right: BorderSide(color: themeProvider.borderColor, width: sideBorder),
                          ),
                          boxShadow: [BoxShadow(color: themeProvider.cardShadowColor, blurRadius: 10, spreadRadius: 2)],
                        ),
                        child: results.isEmpty
                            ? Center(
                                child: Text('Sin resultados', style: TextStyle(color: themeProvider.textMutedColor)),
                              )
                            : GridView.builder(
                                padding: gridPadding,
                                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  childAspectRatio: 1,
                                  mainAxisSpacing: rowSpacing,
                                  crossAxisSpacing: crossSpacing,
                                ),
                                itemCount: results.length,
                                itemBuilder: (context, index) {
                                  final (product, location) = results[index];
                                  final category = product.getCategory(isShared: isShared);
                                  return ProductBubble(
                                    key: ValueKey('search-${product.id}-${location.name}'),
                                    label: product.name,
                                    amount: product.amount,
                                    icon: product.icon,
                                    productAdd: location,
                                    categoryColor: location == ProductAdd.active
                                        ? shoppingProvider.customCategoryColor(listName, category) ??
                                              themeProvider.getCategoryColor(category, categories)
                                        : null,
                                    onTap: location == ProductAdd.active
                                        ? () => shoppingProvider.moveActiveProductToFrequent(listName, product.id)
                                        : () => shoppingProvider.moveFrequentProductToActive(listName, product.id),
                                    onLongPress: () => onEdit(product),
                                    isRemoving: shoppingProvider.isRemovingProduct(product.id),
                                    fadeOut: shoppingProvider.isFadingProduct(product.id),
                                  );
                                },
                              ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class ProductSearchDismissBarrier extends StatelessWidget {
  const ProductSearchDismissBarrier({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: focusNode,
      builder: (context, child) => focusNode.hasFocus
          ? Positioned.fill(
              child: ModalBarrier(color: Colors.black54, dismissible: true, onDismiss: focusNode.unfocus),
            )
          : const SizedBox.shrink(),
    );
  }
}

class ProductSearchBackHandler extends StatefulWidget {
  const ProductSearchBackHandler({super.key, required this.focusNode, required this.onLeave, required this.child});

  final FocusNode focusNode;
  final VoidCallback onLeave;
  final Widget child;

  @override
  State<ProductSearchBackHandler> createState() => _ProductSearchBackHandlerState();
}

class _ProductSearchBackHandlerState extends State<ProductSearchBackHandler> with WidgetsBindingObserver {
  bool _keyboardWasVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardWasVisible = View.of(context).viewInsets.bottom > 0;
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final keyboardVisible = View.of(context).viewInsets.bottom > 0;
    if (_keyboardWasVisible &&
        !keyboardVisible &&
        widget.focusNode.hasFocus &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      widget.focusNode.unfocus();
    }
    _keyboardWasVisible = keyboardVisible;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (widget.focusNode.hasFocus) {
          widget.focusNode.unfocus();
        } else {
          widget.onLeave();
        }
      },
      child: widget.child,
    );
  }
}

class ListMainPage extends StatefulWidget {
  const ListMainPage({super.key, required this.listName});

  final String listName;

  @override
  State<ListMainPage> createState() => _ListMainPageState();
}

class _ListMainPageState extends State<ListMainPage> {
  final TextEditingController _productNameController = TextEditingController();
  final focusNode = FocusNode();

  int _selectedIndex = 0;
  final Map<String, ProductAdd> _productLocations = {};
  bool _initialProductsRegistered = false;

  // Reference al Provider para el dispose seguro
  ShoppingProvider? _shoppingProvider;

  // Bandera para evitar ejecuciones múltiples durante la redirección
  bool _isNavigatingAway = false;
  bool _isLeaving = false;

  int _pendingNotificationCount = 0;
  String? _observedInvitationUid;
  StreamSubscription<int>? _invitationCountSubscription;

  // Antiguo
  // @override
  // void initState() {
  //   super.initState();
  //   context.read<SessionProvider>().setLastRoute(
  //     route: 'listMain',
  //     listName: widget.listName,
  //   );
  //   WidgetsBinding.instance.addPostFrameCallback((_) {
  //     if (mounted) context.read<ShoppingProvider>().syncNow();
  //   });
  // }

  @override
  void initState() {
    super.initState();
    context.read<SessionProvider>().setLastRoute(route: 'listMain', listName: widget.listName);
    focusNode.addListener(_clearInputOnDismiss);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ShoppingProvider>().syncNow();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // Suscripción segura
    final provider = context.read<ShoppingProvider>();
    if (_shoppingProvider != provider) {
      _shoppingProvider?.removeListener(_checkIfListDeleted);
      _shoppingProvider = provider;
      _shoppingProvider?.addListener(_checkIfListDeleted);
    }

    final sessionProvider = context.read<SessionProvider>();
    final uid = sessionProvider.isLoggedIn ? sessionProvider.uid : null;
    if (uid == _observedInvitationUid) return;

    _observedInvitationUid = uid;
    _invitationCountSubscription?.cancel();
    _invitationCountSubscription = null;

    if (uid == null) {
      if (_pendingNotificationCount != 0) {
        setState(() => _pendingNotificationCount = 0);
      }
      return;
    }

    _invitationCountSubscription = provider.watchPendingShareInvitationCount().listen((count) {
      if (mounted && count != _pendingNotificationCount) {
        setState(() => _pendingNotificationCount = count);
      }
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _invitationCountSubscription?.cancel();
    // Limpieza de listeners y controladores para evitar memory leaks
    _shoppingProvider?.removeListener(_checkIfListDeleted);
    _productNameController.dispose();
    focusNode.dispose();
    super.dispose();
  }

  void _clearInputOnDismiss() {
    // Si hay otra ruta encima (el editor de un resultado), la búsqueda se conserva.
    if (!mounted || focusNode.hasFocus || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _productNameController.clear();
  }

  void _checkIfListDeleted() {
    // Si el widget no está montado o ya se inició la navegación, salimos
    if (!mounted || _isNavigatingAway) return;

    final shoppingProvider = _shoppingProvider;
    if (shoppingProvider == null) return;

    if (!shoppingProvider.shoppingLists.containsKey(widget.listName)) {
      // Marcamos inmediatamente que ya estamos en proceso de salida
      _isNavigatingAway = true;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;

        // Limpiamos cualquier SnackBar previo antes de mostrar el nuevo
        ScaffoldMessenger.of(context).clearSnackBars();

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('La lista "${widget.listName}" ha sido eliminada por el propietario.'),
            backgroundColor: context.read<ThemeProvider>().dangerColor,
          ),
        );

        Navigator.of(
          context,
        ).pushAndRemoveUntil(MaterialPageRoute(builder: (context) => const ListManager()), (route) => false);
      });
    }
  }

  bool _shouldAnimateProduct(Product product, ProductAdd location) {
    final previousLocation = _productLocations[product.id];
    _productLocations[product.id] = location;

    if (!_initialProductsRegistered) return false;
    return previousLocation == null || previousLocation != location;
  }

  String _syncTooltip(ShoppingProvider provider) {
    switch (provider.syncStatus) {
      case ShoppingSyncStatus.offline:
        return 'Modo offline';
      case ShoppingSyncStatus.syncing:
        return 'Sincronizando...';
      case ShoppingSyncStatus.synced:
        final lastSyncedAt = provider.lastSyncedAt;
        if (lastSyncedAt == null) return 'Sincronizado';
        final hour = lastSyncedAt.hour.toString().padLeft(2, '0');
        final minute = lastSyncedAt.minute.toString().padLeft(2, '0');
        return 'Sincronizado a las $hour:$minute';
      case ShoppingSyncStatus.error:
        return 'Error de sincronización. Toca para reintentar';
    }
  }

  IconData _syncIcon(ShoppingProvider provider) {
    switch (provider.syncStatus) {
      case ShoppingSyncStatus.offline:
        return Icons.cloud_off_outlined;
      case ShoppingSyncStatus.syncing:
        return Icons.sync;
      case ShoppingSyncStatus.synced:
        return Icons.cloud_done_outlined;
      case ShoppingSyncStatus.error:
        return Icons.cloud_off_outlined;
    }
  }

  Color _syncColor(ShoppingProvider provider) {
    switch (provider.syncStatus) {
      case ShoppingSyncStatus.offline:
        return Colors.grey;
      case ShoppingSyncStatus.syncing:
        return Colors.orange;
      case ShoppingSyncStatus.synced:
        return Colors.green;
      case ShoppingSyncStatus.error:
        return Colors.red;
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessionProvider = context.watch<SessionProvider>();
    final shoppingProvider = context.watch<ShoppingProvider>();
    final themeProvider = context.watch<ThemeProvider>();

    // Validación ANTIGUA de existencia de la lista actual
    // if (!shoppingProvider.shoppingLists.containsKey(widget.listName)) {
    //   WidgetsBinding.instance.addPostFrameCallback((_) {
    //     if (!mounted) return;

    //     // 1. Mostrar un aviso informativo al usuario
    //     ScaffoldMessenger.of(context).showSnackBar(
    //       SnackBar(
    //         content: Text('La lista "${widget.listName}" ha sido eliminada por el propietario.'),
    //         backgroundColor: themeProvider.dangerColor,
    //       ),
    //     );

    //     // 2. Redirigir hacia ListManager reemplazando la ruta actual
    //     Navigator.pushReplacement(
    //       context,
    //       MaterialPageRoute(builder: (context) => const ListManager()),
    //     );
    //   });

    //   // Retornar un Scaffold temporal mientras se procesa el callback de navegación
    //   return const Scaffold(
    //     body: Center(child: CircularProgressIndicator()),
    //   );
    // }

    // Si la lista ya no existe mientras se construye el árbol, mostramos un loader
    // mientras `_checkIfListDeleted` se encarga de la redirección.
    if (!shoppingProvider.shoppingLists.containsKey(widget.listName)) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final activeProducts2 = shoppingProvider.activeProductsForList(widget.listName);
    final frequentProducts2 = shoppingProvider.frequentProductsForList(widget.listName);

    final viewInsetsBottom = MediaQuery.of(context).viewInsets.bottom;
    final isKeyboardOpen = viewInsetsBottom > 0;

    return ProductSearchBackHandler(
      focusNode: focusNode,
      onLeave: _leaveList,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        extendBody: _selectedIndex == 0,
        appBar: AppBar(
          toolbarHeight: 40,
          elevation: 2,
          shadowColor: themeProvider.cardShadowColor,
          leading: BackButton(onPressed: _leaveList),
          title: AutoSizeText(
            _selectedIndex == 0
                ? widget.listName
                : _selectedIndex == 1
                ? 'Perfil'
                : 'Compartido',
            maxLines: 1,
            minFontSize: 10,
            stepGranularity: 1,
            overflow: TextOverflow.ellipsis,
          ),
          centerTitle: true,
          actions: [
            Tooltip(
              message: _syncTooltip(shoppingProvider),
              child: IconButton(
                onPressed: shoppingProvider.syncStatus == ShoppingSyncStatus.error
                    ? () => shoppingProvider.saveToStorage()
                    : null,
                icon: Icon(_syncIcon(shoppingProvider), color: _syncColor(shoppingProvider)),
              ),
            ),
            PopupMenuButton<_ListMainAction>(
              tooltip: 'Más opciones',
              icon: SizedBox(
                width: 32,
                height: 32,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Center(child: Icon(Icons.more_vert)),
                    if (sessionProvider.isLoggedIn && _pendingNotificationCount > 0)
                      Positioned(
                        right: -5,
                        bottom: -4,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                            border: Border.all(color: Theme.of(context).colorScheme.surface, width: 1.5),
                          ),
                          child: Text(
                            _pendingNotificationCount > 99 ? '99+' : '$_pendingNotificationCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              color: themeProvider.surfaceSoft,
              elevation: 6,
              shadowColor: themeProvider.cardShadowColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: themeProvider.borderColor, width: 1.5),
              ),
              onSelected: (action) {
                switch (action) {
                  case _ListMainAction.notifications:
                    Navigator.push(context, MaterialPageRoute(builder: (context) => const NotificationsPage()));
                  case _ListMainAction.settings:
                    Navigator.push(context, MaterialPageRoute(builder: (context) => const ConfigPage()));
                }
              },
              itemBuilder: (context) => [
                if (sessionProvider.isLoggedIn)
                  PopupMenuItem<_ListMainAction>(
                    value: _ListMainAction.notifications,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.notifications_outlined,
                          size: 20,
                          color: themeProvider.primaryColor,
                          weight: 30,
                          shadows: themeProvider.shadowsSoft,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Notificaciones',
                          style: TextStyle(
                            color: themeProvider.textStrongColor,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_pendingNotificationCount > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                            child: Text(
                              _pendingNotificationCount > 99 ? '99+' : '$_pendingNotificationCount',
                              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                PopupMenuItem<_ListMainAction>(
                  value: _ListMainAction.settings,
                  child: Row(
                    children: [
                      Icon(
                        Icons.settings_outlined,
                        size: 20,
                        color: Colors.blueGrey,
                        weight: 30,
                        shadows: themeProvider.shadowsSoft,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Configuración',
                        style: TextStyle(
                          color: themeProvider.textStrongColor,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        body: Stack(
          children: [
            SizedBox.expand(
              child: OverflowBox(
                alignment: Alignment.topCenter,
                minWidth: MediaQuery.of(context).size.width,
                maxWidth: MediaQuery.of(context).size.width,
                minHeight: MediaQuery.of(context).size.height * 0.83,
                maxHeight: MediaQuery.of(context).size.height,
                child: Image.asset(
                  _selectedIndex == 0
                      ? themeProvider.listMainBackgroundImagePath
                      : _selectedIndex == 1
                      ? 'assets/images/background/Background_Profile_Image_1.png'
                      : 'assets/images/background/Background_Sharing_Image_1.jpg',
                  fit: BoxFit.cover,
                ),
              ),
            ),
            RefreshIndicator(
              color: themeProvider.primaryColor,
              onRefresh: shoppingProvider.refreshFromCloud,
              child: IndexedStack(
                index: _selectedIndex,
                children: [
                  _buildListContent(activeProducts2, frequentProducts2, shoppingProvider, themeProvider),
                  const ProfilePage(),
                  SharingPage(listName: widget.listName),
                ],
              ),
            ),
            if (_selectedIndex == 0) ProductSearchDismissBarrier(focusNode: focusNode),
          ],
        ),
        bottomNavigationBar: Padding(
          padding: EdgeInsets.only(bottom: viewInsetsBottom),
          child: _selectedIndex == 0
              ? SafeArea(
                  top: false,
                  bottom: !isKeyboardOpen,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ProductSearchPanel(
                        listName: widget.listName,
                        focusNode: focusNode,
                        controller: _productNameController,
                        shoppingProvider: shoppingProvider,
                        themeProvider: themeProvider,
                        onEdit: (product) => _showProductEditor(shoppingProvider, themeProvider, product),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadiusDirectional.vertical(top: Radius.circular(20)),
                          color: themeProvider.isDarkMode ? Colors.black : Colors.white,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.08),
                              blurRadius: 6,
                              offset: const Offset(0, -2),
                            ),
                          ],
                        ),
                        padding: EdgeInsets.fromLTRB(12, 10, 12, _selectedIndex == 0 ? 10 : 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _productNameController,
                                textCapitalization: TextCapitalization.sentences,
                                maxLength: 30,
                                onTapOutside: (event) {
                                  focusNode.unfocus();
                                },
                                focusNode: focusNode,
                                decoration: InputDecoration(
                                  hintText: 'Me hace falta...',
                                  counterText: '',
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                                  filled: true,
                                  fillColor: themeProvider.surface,
                                  labelStyle: TextStyle(color: themeProvider.textMutedColor),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(color: themeProvider.borderColor),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(color: themeProvider.primaryColor, width: 1.8),
                                  ),
                                ),
                                onFieldSubmitted: (value) {
                                  _addProduct(shoppingProvider);
                                  focusNode.requestFocus();
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Dentro de la región del campo para que no se vacíe antes de añadir.
                            TextFieldTapRegion(
                              child: ElevatedButton(
                                onPressed: () {
                                  _addProduct(shoppingProvider);
                                  focusNode.unfocus();
                                },
                                style: ElevatedButton.styleFrom(elevation: 3),
                                child: Center(
                                  heightFactor: 0.9,
                                  widthFactor: 0,
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 4.5),
                                    child: Text(
                                      '+',
                                      style: TextStyle(
                                        fontSize: 32,
                                        fontWeight: FontWeight.w900,
                                        color: themeProvider.primaryColor,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!isKeyboardOpen)
                        MainBottomNav(
                          currentIndex: _selectedIndex,
                          showSharedTab: sessionProvider.isLoggedIn,
                          onTap: _onNavigationTap,
                        ),
                    ],
                  ),
                )
              : SafeArea(
                  top: false,
                  child: MainBottomNav(
                    currentIndex: _selectedIndex,
                    showSharedTab: sessionProvider.isLoggedIn,
                    onTap: _onNavigationTap,
                  ),
                ),
        ),
      ),
    );
  }

  void _leaveList() {
    if (_isLeaving) return;
    _isLeaving = true;
    unawaited(context.read<ShoppingProvider>().saveToStorage(mergeCloud: false));
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const ListManager()));
  }

  Widget _buildSortButton(ShoppingProvider shoppingProvider, ThemeProvider themeProvider) {
    final currentOption = shoppingProvider.sortOptionForList(widget.listName);

    return PopupMenuButton<ProductSortOption>(
      initialValue: currentOption,
      tooltip: 'Ordenar productos',
      color: themeProvider.surfaceSoft,
      elevation: 6,
      shadowColor: themeProvider.cardShadowColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: themeProvider.borderColor, width: 1.5),
      ),
      onSelected: (option) {
        shoppingProvider.setSortOptionForList(widget.listName, option);
      },
      itemBuilder: (context) => ProductSortOption.values
          .map(
            (option) => PopupMenuItem<ProductSortOption>(
              value: option,
              child: Row(
                children: [
                  if (option == currentOption)
                    Icon(Icons.check, size: 18, color: themeProvider.primaryColor)
                  else
                    const SizedBox(width: 18),
                  const SizedBox(width: 8),
                  Text(
                    option.label,
                    style: TextStyle(color: themeProvider.textStrongColor, fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          )
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: themeProvider.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.symmetric(
            horizontal: BorderSide(color: themeProvider.borderColor, width: 1),
            vertical: BorderSide(color: themeProvider.borderColor, width: 5),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort, size: 18, color: themeProvider.primaryColor),
            const SizedBox(width: 6),
            Text(
              currentOption.label,
              style: TextStyle(fontSize: 13, color: themeProvider.textStrongColor, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down, size: 20, color: themeProvider.textMutedColor),
          ],
        ),
      ),
    );
  }

  Widget _buildFrequentSortButton(ShoppingProvider shoppingProvider, ThemeProvider themeProvider) {
    final currentOption = shoppingProvider.frequentSortOption;

    return PopupMenuButton<FrequentSortOption>(
      initialValue: currentOption,
      tooltip: 'Ordenar productos frecuentes',
      color: themeProvider.surfaceSoft,
      elevation: 6,
      shadowColor: themeProvider.cardShadowColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: themeProvider.borderColor, width: 1.5),
      ),
      onSelected: (option) {
        shoppingProvider.setFrequentSortOption(widget.listName, option);
      },
      itemBuilder: (context) => FrequentSortOption.values
          .map(
            (option) => PopupMenuItem<FrequentSortOption>(
              value: option,
              child: Row(
                children: [
                  if (option == currentOption)
                    Icon(Icons.check, size: 18, color: themeProvider.primaryColor)
                  else
                    const SizedBox(width: 18),
                  const SizedBox(width: 8),
                  Text(
                    option.displayName,
                    style: TextStyle(color: themeProvider.textStrongColor, fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          )
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: themeProvider.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.symmetric(
            horizontal: BorderSide(color: themeProvider.borderColor, width: 1),
            vertical: BorderSide(color: themeProvider.borderColor, width: 5),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort, size: 18, color: themeProvider.primaryColor),
            const SizedBox(width: 6),
            Text(
              currentOption.displayName,
              style: TextStyle(fontSize: 13, color: themeProvider.textStrongColor, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down, size: 20, color: themeProvider.textMutedColor),
          ],
        ),
      ),
    );
  }

  Widget _buildListContent(
    List<Product> activeProducts,
    List<Product> frequentProducts,
    ShoppingProvider shoppingProvider,
    ThemeProvider themeProvider,
  ) {
    if (!_initialProductsRegistered) {
      for (final product in activeProducts) {
        _productLocations[product.id] = ProductAdd.active;
      }
      for (final product in frequentProducts) {
        _productLocations[product.id] = ProductAdd.frequent;
      }
      _initialProductsRegistered = true;
    }

    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4),
      child: CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: 8)),
          SliverToBoxAdapter(
            child: Align(alignment: Alignment.centerRight, child: _buildSortButton(shoppingProvider, themeProvider)),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 6)),
          SliverToBoxAdapter(
            child: AnimatedProductGrid(
              // Cambiar de orden recrea la cuadrícula, sin desplazamientos.
              key: ValueKey('active-${shoppingProvider.sortOptionForList(widget.listName).name}'),
              spacing: 1,
              children: [
                for (final product in activeProducts)
                  ProductBubble(
                    key: ValueKey('${product.id}-active'),
                    label: product.name,
                    amount: product.amount,
                    icon: product.icon,
                    productAdd: ProductAdd.active,
                    categoryColor: _categoryColor(
                      shoppingProvider,
                      themeProvider,
                      product.getCategory(isShared: shoppingProvider.isSharedList(widget.listName)),
                      shoppingProvider.categoriesForList(widget.listName),
                    ),
                    animateOnEntry: _shouldAnimateProduct(product, ProductAdd.active),
                    isRemoving: shoppingProvider.isRemovingProduct(product.id),
                    fadeOut: shoppingProvider.isFadingProduct(product.id),
                    onLongPress: () => _showProductEditor(shoppingProvider, themeProvider, product),
                    onTap: () => _removeActiveProduct(shoppingProvider, product.id),
                  ),
              ],
            ),
          ),
          if (frequentProducts.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 20, bottom: 8, left: 5, right: 5),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Container(
                        height: 35,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.symmetric(
                            horizontal: BorderSide(color: themeProvider.borderColor, width: 1),
                            vertical: BorderSide(color: themeProvider.borderColor, width: 5),
                          ),
                          boxShadow: [BoxShadow(color: themeProvider.borderColor, spreadRadius: 1.5)],
                          color: themeProvider.surface,
                          // gradient: LinearGradient(
                          //   begin: Alignment.topLeft,
                          //   end: Alignment.bottomRight,
                          //   colors: themeProvider.gradientColors2,
                          // ),
                        ),
                        child: Center(
                          child: Stack(
                            children: [
                              Text(
                                'Frecuentes',
                                style: TextStyle(
                                  // color: Colors.black,
                                  fontSize: 20,
                                  letterSpacing: 1.0,
                                  wordSpacing: 3.0,
                                  fontWeight: FontWeight.w600,
                                  foreground: Paint()
                                    ..style = PaintingStyle.stroke
                                    ..strokeWidth = 0.5
                                    ..color = themeProvider.primaryColor,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black.withValues(alpha: 0.2),
                                      blurRadius: 4,
                                      offset: Offset(0, 0),
                                    ),
                                    Shadow(
                                      color: Colors.black.withValues(alpha: 0.1),
                                      blurRadius: 2,
                                      offset: Offset(0, 0),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                'Frecuentes',
                                style: TextStyle(
                                  color: themeProvider.textStrongColor,
                                  fontSize: 20,
                                  letterSpacing: 1.0,
                                  wordSpacing: 3.0,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: _buildFrequentSortButton(shoppingProvider, themeProvider),
                    ),
                  ],
                ),
              ),
            ),
          if (frequentProducts.isNotEmpty)
            SliverToBoxAdapter(
              child: AnimatedProductGrid(
                key: ValueKey('frequent-${shoppingProvider.frequentSortOptionForList(widget.listName).name}'),
                spacing: 2,
                children: [
                  for (final product in frequentProducts)
                    ProductBubble(
                      key: ValueKey('${product.id}-frequent'),
                      label: product.name,
                      amount: product.amount,
                      icon: product.icon,
                      productAdd: ProductAdd.frequent,
                      animateOnEntry: _shouldAnimateProduct(product, ProductAdd.frequent),
                      isRemoving: shoppingProvider.isRemovingProduct(product.id),
                      fadeOut: shoppingProvider.isFadingProduct(product.id),
                      onLongPress: () => _showProductEditor(shoppingProvider, themeProvider, product),
                      onTap: () => _removeFrequentProduct(shoppingProvider, product.id),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _addProduct(ShoppingProvider shoppingProvider) {
    final name = _productNameController.text.trim();
    if (name.isEmpty) return;

    shoppingProvider.addActiveProductToList(widget.listName, name);
    _productNameController.clear();
  }

  void _removeActiveProduct(ShoppingProvider shoppingProvider, String productId) {
    shoppingProvider.moveActiveProductToFrequent(widget.listName, productId);
  }

  void _removeFrequentProduct(ShoppingProvider shoppingProvider, String productId) {
    shoppingProvider.moveFrequentProductToActive(widget.listName, productId);
  }

  Future<void> _showProductEditor(
    ShoppingProvider shoppingProvider,
    ThemeProvider themeProvider,
    Product product,
  ) async {
    final isShared = shoppingProvider.isSharedList(widget.listName);

    final nameController = TextEditingController(text: product.name);
    final frequencyController = TextEditingController(text: product.frequency.toString());
    final priceController = TextEditingController(text: product.price?.toString() ?? '');
    final pricePerKiloController = TextEditingController(text: product.pricePerKilo?.toString() ?? '');
    final amountController = TextEditingController(text: product.amount.toString());
    final imageUrlController = TextEditingController(text: product.imageUrl ?? '');

    String selectedCategory = product.getCategory(isShared: isShared);
    String? selectedIcon = product.icon;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (modalContext) {
          return StatefulBuilder(
            builder: (BuildContext context, StateSetter setModalState) {
              final availableCategories = shoppingProvider.categoriesForList(widget.listName);

              if (!availableCategories.contains(selectedCategory)) {
                selectedCategory = 'Genérico';
              }

              return SafeArea(
                child: Container(
                  padding: EdgeInsets.only(
                    left: 20,
                    right: 20,
                    top: 20,
                    bottom: MediaQuery.of(context).viewInsets.bottom + 20,
                  ),
                  decoration: BoxDecoration(
                    color: themeProvider.surface,
                    borderRadius: const BorderRadius.only(topLeft: Radius.circular(20), topRight: Radius.circular(20)),
                    border: Border(
                      top: BorderSide(color: themeProvider.borderColor, width: 3),
                      left: BorderSide(color: themeProvider.borderColor, width: 1),
                      right: BorderSide(color: themeProvider.borderColor, width: 1),
                    ),
                    boxShadow: [BoxShadow(color: themeProvider.cardShadowColor, blurRadius: 10, spreadRadius: 2)],
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Text(
                            'Editar Producto',
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              color: themeProvider.textStrongColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: nameController,
                          maxLength: 30,
                          decoration: InputDecoration(
                            labelText: 'Nombre',
                            counterText: '',
                            border: const OutlineInputBorder(),
                            labelStyle: TextStyle(color: themeProvider.textMutedColor),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: themeProvider.primaryColor, width: 2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: InkWell(
                                onTap: () async {
                                  FocusManager.instance.primaryFocus?.unfocus();

                                  final selectedResult = await showDialog<String>(
                                    context: context,
                                    barrierDismissible: true,
                                    builder: (dialogContext) {
                                      return StatefulBuilder(
                                        builder: (context, setDialogState) {
                                          final currentCategories = shoppingProvider.categoriesForList(widget.listName);
                                          final customCategoriesCount = currentCategories
                                              .where((cat) => cat != 'Genérico')
                                              .length;
                                          final canReorder = customCategoriesCount > 1;
                                          final canColor = customCategoriesCount > 0;

                                          return AlertDialog(
                                            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
                                            backgroundColor: themeProvider.surface,
                                            elevation: 10,
                                            shadowColor: themeProvider.cardShadowColor,
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(16),
                                              side: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                            ),
                                            titlePadding: const EdgeInsets.fromLTRB(14, 24, 14, 0),
                                            contentPadding: const EdgeInsets.only(left: 14, right: 14, bottom: 14),
                                            title: const Center(
                                              child: Text(
                                                'Seleccionar Categoría',
                                                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w500),
                                              ),
                                            ),
                                            content: SizedBox(
                                              width: double.maxFinite,
                                              child: ConstrainedBox(
                                                constraints: BoxConstraints(
                                                  maxHeight: MediaQuery.of(context).size.height * 0.8,
                                                ),
                                                child: Builder(
                                                  builder: (context) {
                                                    final scrollController = ScrollController();
                                                    bool canScrollUp = false;
                                                    bool canScrollDown = false;

                                                    return StatefulBuilder(
                                                      builder: (context, setInnerState) {
                                                        void updateScrollIndicators() {
                                                          if (!scrollController.hasClients) {
                                                            return;
                                                          }
                                                          final maxScroll = scrollController.position.maxScrollExtent;
                                                          final currentScroll = scrollController.offset;

                                                          final showUp = currentScroll > 5;
                                                          final showDown =
                                                              maxScroll > 0 && currentScroll < (maxScroll - 5);

                                                          if (showUp != canScrollUp || showDown != canScrollDown) {
                                                            setInnerState(() {
                                                              canScrollUp = showUp;
                                                              canScrollDown = showDown;
                                                            });
                                                          }
                                                        }

                                                        scrollController.addListener(updateScrollIndicators);

                                                        WidgetsBinding.instance.addPostFrameCallback((_) {
                                                          updateScrollIndicators();
                                                        });

                                                        return Column(
                                                          mainAxisSize: MainAxisSize.min,
                                                          children: [
                                                            AnimatedOpacity(
                                                              duration: const Duration(milliseconds: 200),
                                                              opacity: canScrollUp ? 1.0 : 0.0,
                                                              child: SizedBox(
                                                                height: 22,
                                                                child: Center(
                                                                  child: Icon(
                                                                    Icons.keyboard_arrow_up,
                                                                    size: 40,
                                                                    color: themeProvider.primaryColor,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                            const SizedBox(height: 10),
                                                            Flexible(
                                                              child: SingleChildScrollView(
                                                                controller: scrollController,
                                                                child: RadioGroup<String>(
                                                                  groupValue:
                                                                      selectedCategory, // <- Aquí debe ser groupValue en lugar de value
                                                                  onChanged: (String? val) {
                                                                    if (val != null) {
                                                                      Navigator.pop(dialogContext, val);
                                                                    }
                                                                  },
                                                                  child: Column(
                                                                    children: currentCategories.map((cat) {
                                                                      return Padding(
                                                                        padding: const EdgeInsets.symmetric(
                                                                          vertical: 2.0,
                                                                        ),
                                                                        child: Row(
                                                                          children: [
                                                                            Expanded(
                                                                              child: InkWell(
                                                                                borderRadius: BorderRadius.circular(8),
                                                                                onTap: () {
                                                                                  Navigator.pop(dialogContext, cat);
                                                                                },
                                                                                child: Padding(
                                                                                  padding: const EdgeInsets.symmetric(
                                                                                    vertical: 4.0,
                                                                                  ),
                                                                                  child: Row(
                                                                                    children: [
                                                                                      Radio<String>(value: cat),
                                                                                      Expanded(
                                                                                        child: AutoSizeText(
                                                                                          cat,
                                                                                          maxLines: 1,
                                                                                          minFontSize: 8,
                                                                                          stepGranularity: 1,
                                                                                          overflow:
                                                                                              TextOverflow.ellipsis,
                                                                                          style: TextStyle(
                                                                                            fontSize: 16,
                                                                                            color: themeProvider
                                                                                                .textStrongColor,
                                                                                            fontWeight: FontWeight.w500,
                                                                                          ),
                                                                                        ),
                                                                                      ),
                                                                                    ],
                                                                                  ),
                                                                                ),
                                                                              ),
                                                                            ),
                                                                            if (cat != 'Genérico')
                                                                              IconButton(
                                                                                tooltip: 'Renombrar',
                                                                                icon: const Icon(
                                                                                  Icons.edit,
                                                                                  color: Colors.blue,
                                                                                ),
                                                                                onPressed: () async {
                                                                                  final renamed =
                                                                                      await _showRenameCategoryDialog(
                                                                                        context,
                                                                                        shoppingProvider,
                                                                                        themeProvider,
                                                                                        cat,
                                                                                      );
                                                                                  if (renamed == null) {
                                                                                    return;
                                                                                  }
                                                                                  if (selectedCategory == cat) {
                                                                                    selectedCategory = renamed;
                                                                                  }
                                                                                  setDialogState(() {});
                                                                                  setModalState(() {});
                                                                                },
                                                                              ),
                                                                            if (cat != 'Genérico')
                                                                              IconButton(
                                                                                icon: const Icon(
                                                                                  Icons.delete,
                                                                                  color: Colors.red,
                                                                                ),
                                                                                onPressed: () async {
                                                                                  // Mostrar diálogo de confirmación
                                                                                  final confirmDelete =
                                                                                      await showDialog<bool>(
                                                                                        context: context,
                                                                                        barrierDismissible: true,
                                                                                        builder: (ctx) => AlertDialog(
                                                                                          backgroundColor:
                                                                                              themeProvider.surface,
                                                                                          elevation: 10,
                                                                                          shadowColor: themeProvider
                                                                                              .cardShadowColor,
                                                                                          shape: RoundedRectangleBorder(
                                                                                            borderRadius:
                                                                                                BorderRadius.circular(
                                                                                                  16,
                                                                                                ),
                                                                                            side: BorderSide(
                                                                                              color: themeProvider
                                                                                                  .borderColor,
                                                                                              width: 1.5,
                                                                                            ),
                                                                                          ),
                                                                                          titlePadding:
                                                                                              const EdgeInsets.fromLTRB(
                                                                                                24,
                                                                                                20,
                                                                                                24,
                                                                                                10,
                                                                                              ),
                                                                                          contentPadding:
                                                                                              const EdgeInsets.symmetric(
                                                                                                horizontal: 24,
                                                                                                vertical: 10,
                                                                                              ),
                                                                                          title: const Center(
                                                                                            child: Text(
                                                                                              'Eliminar Categoría',
                                                                                              style: TextStyle(
                                                                                                fontSize: 22,
                                                                                                fontWeight:
                                                                                                    FontWeight.w500,
                                                                                              ),
                                                                                            ),
                                                                                          ),
                                                                                          content: Text(
                                                                                            '"$cat"',
                                                                                            textAlign: TextAlign.center,
                                                                                            style: TextStyle(
                                                                                              fontSize: 16,
                                                                                              color: themeProvider
                                                                                                  .textStrongColor,
                                                                                              fontWeight: FontWeight(
                                                                                                600,
                                                                                              ),
                                                                                            ),
                                                                                          ),
                                                                                          actionsAlignment:
                                                                                              MainAxisAlignment
                                                                                                  .spaceEvenly,
                                                                                          actionsPadding:
                                                                                              const EdgeInsets.only(
                                                                                                bottom: 12,
                                                                                                top: 8,
                                                                                              ),
                                                                                          actions: [
                                                                                            TextButton(
                                                                                              onPressed: () =>
                                                                                                  Navigator.pop(
                                                                                                    ctx,
                                                                                                    false,
                                                                                                  ),
                                                                                              child: const Text(
                                                                                                'Cancelar',
                                                                                                style: TextStyle(
                                                                                                  fontSize: 16,
                                                                                                ),
                                                                                              ),
                                                                                            ),
                                                                                            TextButton(
                                                                                              onPressed: () =>
                                                                                                  Navigator.pop(
                                                                                                    ctx,
                                                                                                    true,
                                                                                                  ),
                                                                                              child: const Text(
                                                                                                'Eliminar',
                                                                                                style: TextStyle(
                                                                                                  fontSize: 16,
                                                                                                  color: Colors.red,
                                                                                                  fontWeight:
                                                                                                      FontWeight.bold,
                                                                                                ),
                                                                                              ),
                                                                                            ),
                                                                                          ],
                                                                                        ),
                                                                                      );

                                                                                  // Si el usuario confirma la eliminación
                                                                                  if (confirmDelete == true) {
                                                                                    shoppingProvider
                                                                                        .removeCategoryFromList(
                                                                                          widget.listName,
                                                                                          cat,
                                                                                        );
                                                                                    if (selectedCategory == cat) {
                                                                                      selectedCategory = 'Genérico';
                                                                                    }
                                                                                    setDialogState(() {});
                                                                                    setModalState(() {});
                                                                                  }
                                                                                },
                                                                              ),
                                                                          ],
                                                                        ),
                                                                      );
                                                                    }).toList(),
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                            AnimatedOpacity(
                                                              duration: const Duration(milliseconds: 200),
                                                              opacity: canScrollDown ? 1.0 : 0.0,
                                                              child: SizedBox(
                                                                height: 22,
                                                                child: Center(
                                                                  child: Icon(
                                                                    Icons.keyboard_arrow_down,
                                                                    size: 40,
                                                                    color: themeProvider.primaryColor,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                            const Divider(),
                                                            ListTile(
                                                              title: const Center(
                                                                child: Row(
                                                                  mainAxisSize: MainAxisSize.min,
                                                                  children: [
                                                                    Icon(Icons.add, color: Colors.blue),
                                                                    SizedBox(width: 8),
                                                                    Text(
                                                                      'Crear categoría',
                                                                      style: TextStyle(
                                                                        color: Colors.blue,
                                                                        fontWeight: FontWeight.w500,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                              onTap: () async {
                                                                final created = await _showCreateCategoryDialog(
                                                                  context,
                                                                  shoppingProvider,
                                                                  themeProvider,
                                                                );
                                                                if (created) {
                                                                  setDialogState(() {});
                                                                  setModalState(() {});
                                                                }
                                                              },
                                                            ),
                                                            const Divider(),
                                                            ListTile(
                                                              enabled: canReorder,
                                                              title: Center(
                                                                child: Row(
                                                                  mainAxisSize: MainAxisSize.min,
                                                                  children: [
                                                                    Icon(
                                                                      Icons.swap_vert,
                                                                      color: canReorder ? Colors.orange : Colors.grey,
                                                                    ),
                                                                    const SizedBox(width: 8),
                                                                    Text(
                                                                      'Reordenar categorías',
                                                                      style: TextStyle(
                                                                        color: canReorder ? Colors.orange : Colors.grey,
                                                                        fontWeight: FontWeight.w500,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                              onTap: canReorder
                                                                  ? () async {
                                                                      await _showReorderCategoriesDialog(
                                                                        dialogContext,
                                                                        shoppingProvider,
                                                                        themeProvider,
                                                                        widget.listName,
                                                                      );
                                                                      setDialogState(() {});
                                                                      setModalState(() {});
                                                                    }
                                                                  : null,
                                                            ),
                                                            const Divider(),
                                                            ListTile(
                                                              enabled: canColor,
                                                              title: Center(
                                                                child: Row(
                                                                  mainAxisSize: MainAxisSize.min,
                                                                  children: [
                                                                    Icon(
                                                                      Icons.palette,
                                                                      color: canColor ? Colors.purple : Colors.grey,
                                                                    ),
                                                                    const SizedBox(width: 8),
                                                                    Text(
                                                                      'Color categoría',
                                                                      style: TextStyle(
                                                                        color: canColor ? Colors.purple : Colors.grey,
                                                                        fontWeight: FontWeight.w500,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                              onTap: canColor
                                                                  ? () async {
                                                                      await _showCategoryColorDialog(
                                                                        dialogContext,
                                                                        shoppingProvider,
                                                                        themeProvider,
                                                                        widget.listName,
                                                                      );
                                                                      setDialogState(() {});
                                                                      setModalState(() {});
                                                                    }
                                                                  : null,
                                                            ),
                                                          ],
                                                        );
                                                      },
                                                    );
                                                  },
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      );
                                    },
                                  );

                                  if (selectedResult != null) {
                                    setModalState(() {
                                      selectedCategory = selectedResult;
                                    });
                                  }
                                },
                                child: InputDecorator(
                                  decoration: InputDecoration(
                                    labelText: 'Categoría',
                                    border: const OutlineInputBorder(),
                                    labelStyle: TextStyle(color: themeProvider.textMutedColor),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      AutoSizeText(selectedCategory, maxFontSize: 15, minFontSize: 8, maxLines: 1),
                                      const Icon(Icons.arrow_drop_down),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 1,
                              child: InkWell(
                                onTap: () async {
                                  FocusManager.instance.primaryFocus?.unfocus();

                                  final chosenIcon = await showDialog<String?>(
                                    context: context,
                                    barrierDismissible: true,
                                    builder: (dialogContext) {
                                      return AlertDialog(
                                        backgroundColor: themeProvider.surface,
                                        elevation: 10,
                                        shadowColor: themeProvider.cardShadowColor,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(16),
                                          side: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                        ),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                        title: const Center(
                                          child: Text(
                                            'Seleccionar Icono',
                                            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w500),
                                          ),
                                        ),
                                        content: SizedBox(
                                          width: double.maxFinite,
                                          child: SingleChildScrollView(
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                ListTile(
                                                  leading: const Icon(Icons.block, color: Colors.grey),
                                                  title: const Text('Sin icono'),
                                                  trailing: selectedIcon == null
                                                      ? const Icon(Icons.check, color: Colors.blue)
                                                      : null,
                                                  onTap: () => Navigator.pop(dialogContext, 'CLEAR'),
                                                ),
                                                const Divider(),
                                                ...themeProvider.availableIconsSvg.entries.map((entry) {
                                                  return ListTile(
                                                    leading: SvgPicture.asset(entry.value),
                                                    title: Text(entry.key),
                                                    trailing: selectedIcon == entry.key
                                                        ? const Icon(Icons.check, color: Colors.blue)
                                                        : null,
                                                    onTap: () => Navigator.pop(dialogContext, entry.key),
                                                  );
                                                }),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  );

                                  if (chosenIcon != null) {
                                    setModalState(() {
                                      selectedIcon = chosenIcon == 'CLEAR' ? null : chosenIcon;
                                    });
                                  }
                                },
                                child: InputDecorator(
                                  decoration: InputDecoration(
                                    labelText: 'Icono',
                                    border: const OutlineInputBorder(),
                                    labelStyle: TextStyle(color: themeProvider.textMutedColor),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Row(
                                        children: [
                                          if (selectedIcon != null &&
                                              themeProvider.availableIconsSvg.containsKey(selectedIcon))
                                            SvgPicture.asset(
                                              themeProvider.availableIconsSvg[selectedIcon]!,
                                              width: 25,
                                              height: 25,
                                              fit: BoxFit.fitHeight,
                                            )
                                          else
                                            const Center(
                                              child: AutoSizeText(
                                                'No',
                                                maxFontSize: 16,
                                                minFontSize: 10,
                                                maxLines: 1,
                                                style: TextStyle(color: Colors.grey),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const Icon(Icons.arrow_drop_down),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: frequencyController,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: 'Frecuencia',
                                  floatingLabelBehavior: FloatingLabelBehavior.always,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
                                  border: const OutlineInputBorder(),
                                  labelStyle: TextStyle(fontSize: 14, color: themeProvider.textMutedColor),
                                  enabledBorder: OutlineInputBorder(
                                    borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderSide: BorderSide(color: themeProvider.primaryColor, width: 2),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: amountController,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: 'Cantidad',
                                  floatingLabelBehavior: FloatingLabelBehavior.always,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
                                  border: const OutlineInputBorder(),
                                  labelStyle: TextStyle(fontSize: 14, color: themeProvider.textMutedColor),
                                  enabledBorder: OutlineInputBorder(
                                    borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderSide: BorderSide(color: themeProvider.primaryColor, width: 2),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                textAlign: TextAlign.center,
                                controller: priceController,
                                maxLength: 7,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: 'Precio',
                                  counterText: '',
                                  floatingLabelBehavior: FloatingLabelBehavior.always,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
                                  border: const OutlineInputBorder(),
                                  labelStyle: TextStyle(fontSize: 14, color: themeProvider.textMutedColor),
                                  enabledBorder: OutlineInputBorder(
                                    borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderSide: BorderSide(color: themeProvider.primaryColor, width: 2),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                textAlign: TextAlign.center,
                                controller: pricePerKiloController,
                                maxLength: 7,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: 'Precio/Kg',
                                  counterText: '',
                                  floatingLabelBehavior: FloatingLabelBehavior.always,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
                                  border: const OutlineInputBorder(),
                                  labelStyle: TextStyle(fontSize: 14, color: themeProvider.textMutedColor),
                                  enabledBorder: OutlineInputBorder(
                                    borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderSide: BorderSide(color: themeProvider.primaryColor, width: 2),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: imageUrlController,
                          keyboardType: TextInputType.url,
                          decoration: InputDecoration(
                            labelText: 'URL de imagen',
                            border: const OutlineInputBorder(),
                            labelStyle: TextStyle(fontSize: 14, color: themeProvider.textMutedColor),
                            enabledBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: themeProvider.primaryColor, width: 2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(elevation: 10, backgroundColor: Colors.red),
                                onPressed: () async {
                                  // Mostrar diálogo de confirmación de eliminación de producto
                                  final confirmDelete = await showDialog<bool>(
                                    context: context,
                                    barrierDismissible: true,
                                    builder: (ctx) => AlertDialog(
                                      backgroundColor: themeProvider.surface,
                                      elevation: 10,
                                      shadowColor: themeProvider.cardShadowColor,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                        side: BorderSide(color: themeProvider.borderColor, width: 1.5),
                                      ),
                                      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 10),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                                      title: const Center(
                                        child: Text(
                                          'Eliminar Producto',
                                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500),
                                        ),
                                      ),
                                      content: Text(
                                        '"${product.name}"',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 16,
                                          color: themeProvider.textStrongColor,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      actionsAlignment: MainAxisAlignment.spaceEvenly,
                                      actionsPadding: const EdgeInsets.only(bottom: 12, top: 8),
                                      actions: [
                                        TextButton(
                                          onPressed: () => Navigator.pop(ctx, false),
                                          child: const Text('Cancelar', style: TextStyle(fontSize: 16)),
                                        ),
                                        TextButton(
                                          onPressed: () => Navigator.pop(ctx, true),
                                          child: const Text(
                                            'Eliminar',
                                            style: TextStyle(
                                              fontSize: 16,
                                              color: Colors.red,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );

                                  // Si el usuario confirma la eliminación
                                  if (confirmDelete == true) {
                                    final sheetRoute = context.mounted ? ModalRoute.of(context) : null;
                                    unawaited(
                                      shoppingProvider.removeProductAnimated(
                                        widget.listName,
                                        product.id,
                                        editorClosed: sheetRoute?.completed ?? Future<void>.value(),
                                        fade: ProductBubble.fadeDuration,
                                      ),
                                    );

                                    if (context.mounted) {
                                      Navigator.of(context).pop(); // Cierra la hoja inferior (bottom sheet)
                                    }
                                  }
                                },
                                child: const Text('Borrar', style: TextStyle(color: Colors.white)),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(elevation: 10),
                                onPressed: () {
                                  final name = nameController.text.trim();
                                  final frequency = int.tryParse(frequencyController.text.trim());
                                  final amount = int.tryParse(amountController.text.trim());
                                  final priceText = priceController.text.trim().replaceAll(',', '.');
                                  final price = priceText.isEmpty ? null : double.tryParse(priceText);
                                  final pricePerKiloText = pricePerKiloController.text.trim().replaceAll(',', '.');
                                  final pricePerKilo = pricePerKiloText.isEmpty
                                      ? null
                                      : double.tryParse(pricePerKiloText);
                                  final imageUrl = imageUrlController.text.trim();

                                  if (name.isEmpty ||
                                      frequency == null ||
                                      amount == null ||
                                      (priceText.isNotEmpty && (price == null || price < 0)) ||
                                      (pricePerKiloText.isNotEmpty && (pricePerKilo == null || pricePerKilo < 0))) {
                                    return;
                                  }

                                  shoppingProvider.updateProduct(
                                    widget.listName,
                                    product.id,
                                    name: name,
                                    frequency: frequency,
                                    amount: amount,
                                    price: price,
                                    pricePerKilo: pricePerKilo,
                                    imageUrl: imageUrl.isEmpty ? null : imageUrl,
                                    category: selectedCategory,
                                    icon: selectedIcon,
                                    clearPrice: price == null,
                                    clearPricePerKilo: pricePerKilo == null,
                                    clearImageUrl: imageUrl.isEmpty,
                                  );

                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                                child: const Text('Guardar'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      nameController.dispose();
      frequencyController.dispose();
      priceController.dispose();
      pricePerKiloController.dispose();
      amountController.dispose();
      imageUrlController.dispose();
    }
  }

  /// Devuelve true si se creó la categoría; false si se canceló.
  Future<bool> _showCreateCategoryDialog(
    BuildContext context,
    ShoppingProvider shoppingProvider,
    ThemeProvider themeProvider,
  ) async {
    final controller = TextEditingController();
    String? errorText;

    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void save() {
              final newName = controller.text.trim();
              if (newName.isEmpty) {
                setDialogState(() => errorText = 'Escribe un nombre.');
                return;
              }
              if (!shoppingProvider.addCategoryToList(widget.listName, newName)) {
                setDialogState(() => errorText = 'Categoría existente.');
                return;
              }
              Navigator.pop(dialogContext, true);
            }

            return AlertDialog(
              backgroundColor: themeProvider.surface,
              elevation: 10,
              shadowColor: themeProvider.cardShadowColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: themeProvider.borderColor, width: 1.5),
              ),
              titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              title: const Center(
                child: Text('Nueva Categoría', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w500)),
              ),
              content: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: controller,
                  textAlign: TextAlign.center,
                  textCapitalization: TextCapitalization.sentences,
                  autofocus: true,
                  maxLines: 1,
                  maxLength: 32,
                  onChanged: (_) {
                    if (errorText != null) {
                      setDialogState(() => errorText = null);
                    }
                  },
                  onSubmitted: (_) => save(),
                  decoration: InputDecoration(
                    counterText: '',
                    errorText: errorText,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    filled: true,
                    fillColor: themeProvider.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: themeProvider.borderColor),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: themeProvider.primaryColor, width: 1.8),
                    ),
                  ),
                ),
              ),
              actionsAlignment: MainAxisAlignment.center,
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancelar', style: TextStyle(fontSize: 16)),
                ),
                TextButton(
                  onPressed: save,
                  child: const Text('Añadir', style: TextStyle(fontSize: 16)),
                ),
              ],
            );
          },
        );
      },
    );

    return created ?? false;
  }

  /// Devuelve el nombre final si se renombró (o el mismo si no cambió); null si se canceló.
  Future<String?> _showRenameCategoryDialog(
    BuildContext context,
    ShoppingProvider shoppingProvider,
    ThemeProvider themeProvider,
    String category,
  ) async {
    final controller = TextEditingController(text: category);
    String? errorText;

    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void save() {
              final newName = controller.text.trim();
              if (newName.isEmpty) {
                setDialogState(() => errorText = 'Escribe un nombre.');
                return;
              }
              if (newName == category) {
                Navigator.pop(dialogContext);
                return;
              }
              final ok = shoppingProvider.renameCategoryInList(widget.listName, category, newName);
              if (!ok) {
                setDialogState(() => errorText = 'Categoría existente.');
                return;
              }
              Navigator.pop(dialogContext, newName);
            }

            return AlertDialog(
              backgroundColor: themeProvider.surface,
              elevation: 10,
              shadowColor: themeProvider.cardShadowColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: themeProvider.borderColor, width: 1.5),
              ),
              titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              title: const Center(
                child: Text('Renombrar Categoría', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w500)),
              ),
              content: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: controller,
                  textAlign: TextAlign.center,
                  textCapitalization: TextCapitalization.sentences,
                  autofocus: true,
                  maxLines: 1,
                  maxLength: 32,
                  onChanged: (_) {
                    if (errorText != null) {
                      setDialogState(() => errorText = null);
                    }
                  },
                  onSubmitted: (_) => save(),
                  decoration: InputDecoration(
                    counterText: '',
                    errorText: errorText,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    filled: true,
                    fillColor: themeProvider.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: themeProvider.borderColor),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: themeProvider.borderColor, width: 1.5),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: themeProvider.primaryColor, width: 1.8),
                    ),
                  ),
                ),
              ),
              actionsAlignment: MainAxisAlignment.center,
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancelar', style: TextStyle(fontSize: 16)),
                ),
                TextButton(
                  onPressed: save,
                  child: const Text('Guardar', style: TextStyle(fontSize: 16)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Color _categoryColor(
    ShoppingProvider shoppingProvider,
    ThemeProvider themeProvider,
    String category,
    List<String> categories,
  ) {
    return shoppingProvider.customCategoryColor(widget.listName, category) ??
        themeProvider.getCategoryColor(category, categories);
  }

  Future<void> _showCategoryColorDialog(
    BuildContext context,
    ShoppingProvider shoppingProvider,
    ThemeProvider themeProvider,
    String listName,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final categories = shoppingProvider.categoriesForList(listName);

            return AlertDialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              backgroundColor: themeProvider.surface,
              elevation: 10,
              shadowColor: themeProvider.cardShadowColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: themeProvider.borderColor, width: 1.5),
              ),
              titlePadding: const EdgeInsets.fromLTRB(14, 20, 14, 20),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              title: const Center(
                child: Text('Color Categoría', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w500)),
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final cat in categories)
                      ListTile(
                        enabled: cat != 'Genérico',
                        leading: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: _categoryColor(shoppingProvider, themeProvider, cat, categories),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.black.withValues(alpha: 0.3), width: 1),
                          ),
                        ),
                        title: AutoSizeText(
                          cat,
                          maxLines: 1,
                          minFontSize: 8,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: cat == 'Genérico' ? Colors.grey : themeProvider.textStrongColor,
                          ),
                        ),
                        trailing: cat == 'Genérico' ? const Icon(Icons.lock_outline, size: 18) : null,
                        onTap: cat == 'Genérico'
                            ? null
                            : () async {
                                final picked = await _showColorPickerDialog(
                                  dialogContext,
                                  themeProvider,
                                  cat,
                                  _categoryColor(shoppingProvider, themeProvider, cat, categories),
                                );
                                if (picked == null) return;
                                shoppingProvider.setCategoryColor(listName, cat, picked);
                                setDialogState(() {});
                              },
                      ),
                  ],
                ),
              ),
              actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cerrar'))],
            );
          },
        );
      },
    );
  }

  Future<Color?> _showColorPickerDialog(
    BuildContext context,
    ThemeProvider themeProvider,
    String category,
    Color current,
  ) {
    final options = <Color>[];
    for (final color in themeProvider.categoryColors) {
      if (!options.any((option) => option.toARGB32() == color.toARGB32())) options.add(color);
    }

    return showDialog<Color>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: themeProvider.surface,
          elevation: 10,
          shadowColor: themeProvider.cardShadowColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: themeProvider.borderColor, width: 1.5),
          ),
          titlePadding: const EdgeInsets.fromLTRB(14, 20, 14, 12),
          title: Column(
            children: [
              const Text('Elegir color', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w500)),
              const SizedBox(height: 4),
              Text(
                category,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: themeProvider.textMutedColor),
              ),
            ],
          ),
          content: Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final color in options)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.pop(dialogContext, color),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: color.toARGB32() == current.toARGB32() ? themeProvider.textStrongColor : Colors.black26,
                        width: color.toARGB32() == current.toARGB32() ? 3 : 1,
                      ),
                    ),
                    child: color.toARGB32() == current.toARGB32() ? const Icon(Icons.check, color: Colors.white) : null,
                  ),
                ),
            ],
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar'))],
        );
      },
    );
  }

  Future<void> _showReorderCategoriesDialog(
    BuildContext context,
    ShoppingProvider shoppingProvider,
    ThemeProvider themeProvider,
    String listName,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final allCategories = shoppingProvider.categoriesForList(listName);
            final categories = shoppingProvider.categoriesForList(listName).where((cat) => cat != 'Genérico').toList();

            return AlertDialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              backgroundColor: themeProvider.surface,
              elevation: 10,
              shadowColor: themeProvider.cardShadowColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: themeProvider.borderColor, width: 1.5),
              ),
              titlePadding: const EdgeInsets.fromLTRB(14, 20, 14, 20),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
              title: const Center(
                child: Text('Reordenar Categorías', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w500)),
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
                  child: categories.isEmpty
                      ? const Text('No hay categorías personalizadas.', textAlign: TextAlign.center)
                      : ReorderableListView.builder(
                          shrinkWrap: true,
                          itemCount: categories.length,
                          onReorderItem: (oldIndex, newIndex) {
                            shoppingProvider.reorderCategoriesForList(listName, oldIndex, newIndex);
                            setDialogState(() {});
                          },
                          itemBuilder: (context, index) {
                            final cat = categories[index];
                            final catColor = _categoryColor(shoppingProvider, themeProvider, cat, allCategories);
                            return ListTile(
                              key: ValueKey(cat),
                              leading: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('${index + 1}.', style: const TextStyle(fontWeight: FontWeight.bold)),
                                  const SizedBox(width: 8),
                                  Container(
                                    width: 16,
                                    height: 16,
                                    decoration: BoxDecoration(
                                      color: catColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.black.withValues(alpha: 0.3), width: 1),
                                    ),
                                  ),
                                ],
                              ),
                              title: Text(cat),
                              trailing: const Icon(Icons.drag_handle),
                            );
                          },
                        ),
                ),
              ),
              actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cerrar'))],
            );
          },
        );
      },
    );
  }

  void _onNavigationTap(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }
}
