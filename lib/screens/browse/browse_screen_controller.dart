import 'package:eisenvaultappflutter/models/browse_item.dart';
import 'package:eisenvaultappflutter/services/offline/offline_manager.dart';
import 'package:eisenvaultappflutter/services/api/angora_base_service.dart';
import 'package:eisenvaultappflutter/services/browse/browse_service_factory.dart';
import 'package:eisenvaultappflutter/services/browse/browse_service.dart';
import 'package:eisenvaultappflutter/services/auth/auth_state_manager.dart';
import 'package:eisenvaultappflutter/services/filter_sort/filter_sort_service.dart';
import 'package:eisenvaultappflutter/utils/logger.dart';
import 'package:debounce_throttle/debounce_throttle.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';

/// Controller for the BrowseScreen
/// Separates business logic from UI
class BrowseScreenController extends ChangeNotifier {
  final String baseUrl;
  final String authToken;
  final String instanceType;
  final AngoraBaseService? angoraBaseService;
  final BuildContext context;
  final GlobalKey<ScaffoldState> scaffoldKey;

  // State variables
  bool isLoading = true;
  List<BrowseItem> items = [];
  List<BrowseItem> _allItems = []; // Store all items before filtering
  String? errorMessage;
  List<BrowseItem> navigationStack = [];
  BrowseItem? currentFolder;
  bool _isOffline = false;
  bool _disposed = false;

  bool get isOffline => _isOffline;

  // Selection state
  bool _isInSelectionMode = false;
  final Set<String> _selectedItems = {};

  bool get isInSelectionMode => _isInSelectionMode;
  Set<String> get selectedItems => Set.unmodifiable(_selectedItems);
  int get selectedItemCount => _selectedItems.length;

  void toggleSelectionMode() {
    _isInSelectionMode = !_isInSelectionMode;
    if (!_isInSelectionMode) _selectedItems.clear();
    _notifyListeners();
  }

  void toggleItemSelection(String itemId) {
    if (_selectedItems.contains(itemId)) {
      _selectedItems.remove(itemId);
    } else {
      _selectedItems.add(itemId);
    }
    _notifyListeners();
  }

  bool isItemSelected(String itemId) => _selectedItems.contains(itemId);

  List<BrowseItem> getSelectedBrowseItems() {
    return items.where((item) => _selectedItems.contains(item.id)).toList();
  }

  void clearSelection() {
    _selectedItems.clear();
    _notifyListeners();
  }

  void exitSelectionMode() {
    _isInSelectionMode = false;
    _selectedItems.clear();
    _notifyListeners();
  }

  // Filter and sort state
  FilterSortOptions _filterSortOptions = const FilterSortOptions();

  // Callback for state updates
  final Function()? onStateChanged;

  // Cancel token for network requests
  CancelToken? _cancelToken;

  // Add a debouncer for smoother UI updates
  final _debouncer = Debouncer<void>(
    Duration(milliseconds: 300),
    initialValue: null,
  );

  // Pagination properties
  int _currentPage = 0;
  final int _itemsPerPage = 25;
  bool _hasMoreItems = true;
  bool _isLoadingMore = false;

  final OfflineManager _offlineManager;
  final Set<String> _offlineItems = {};

  Timer? _debounceTimer;

  final Connectivity _connectivity = Connectivity();

  bool? _cachedOfflineResult;
  DateTime? _offlineCheckTime;

  Future<bool> _resolveOfflineState() async {
    final now = DateTime.now();
    if (_cachedOfflineResult != null &&
        _offlineCheckTime != null &&
        now.difference(_offlineCheckTime!) < const Duration(seconds: 5)) {
      return _cachedOfflineResult!;
    }
    _cachedOfflineResult = await _offlineManager.isOffline();
    _offlineCheckTime = now;
    return _cachedOfflineResult!;
  }

  BrowseScreenController({
    required this.baseUrl,
    required this.authToken,
    required this.instanceType,
    required this.onStateChanged,
    required this.context,
    required this.scaffoldKey,
    required OfflineManager offlineManager,
  }) : angoraBaseService =
           instanceType.toLowerCase() == 'angora'
               ? AngoraBaseService(baseUrl)
               : null,
       _offlineManager = offlineManager {
    // Initialize Angora base service if needed
    if (angoraBaseService != null) {
      angoraBaseService!.setToken(authToken);
      // Set up token refresh callback for Angora
      if (instanceType.toLowerCase() == 'angora') {
        angoraBaseService!.setTokenRefreshCallback(
          _createTokenRefreshCallback(),
        );
      }
    }

    // Check initial connectivity
    _checkConnectivity();

    // Set up debouncer listener
    _debouncer.values.listen((_) {
      _notifyListeners();
    });

    _initConnectivityListener();
  }

  /// Helper method to safely notify listeners
  void _notifyListeners() {
    if (_disposed) {
      return; // Don't notify if disposed
    }

    if (onStateChanged != null) {
      onStateChanged!();
    }

    notifyListeners();
  }

  /// Debounced version of state change notification
  void notifyStateChanged() {
    if (_disposed) return; // Don't notify if disposed
    _debouncer.value = null; // Trigger the debouncer
  }

  /// Check initial connectivity state
  Future<void> _checkConnectivity() async {
    try {
      final result = await _connectivity.checkConnectivity();
      // Only consider ConnectivityResult.none as offline
      // ConnectivityResult.other can be VPN connections and should not be treated as offline
      _isOffline = result.contains(ConnectivityResult.none);
      _notifyListeners();
    } catch (e) {
      EVLogger.error('Error checking connectivity', e);
    }
  }

  /// Creates a token refresh callback for Angora services
  /// This callback will be called when a 401 is detected, and it will update
  /// the token in AuthStateManager and return the new token so the service instance
  /// can update its own token
  Future<String?> Function() _createTokenRefreshCallback() {
    return () async {
      try {
        final authStateManager = Provider.of<AuthStateManager>(
          context,
          listen: false,
        );
        EVLogger.info('Token refresh callback invoked');
        final refreshed = await authStateManager.refreshToken();
        if (refreshed) {
          final newToken = authStateManager.currentToken;
          if (newToken != null) {
            // Update token in the controller's base service
            if (angoraBaseService != null) {
              angoraBaseService!.setToken(newToken);
              EVLogger.info(
                'Token updated in BrowseScreenController angoraBaseService',
              );
            }
            EVLogger.info(
              'Token refresh completed successfully, new token length: ${newToken.length}',
            );
            return newToken;
          } else {
            EVLogger.warning('Token refresh succeeded but new token is null');
            return null;
          }
        } else {
          EVLogger.warning('Token refresh failed');
          return null;
        }
      } catch (e) {
        EVLogger.error('Error in token refresh callback', e);
        return null;
      }
    };
  }

  /// Helper method to get browse service with token refresh callback
  /// Gets the latest token from AuthStateManager to ensure we use refreshed tokens
  BrowseService _getBrowseService() {
    // Get the latest token from AuthStateManager in case it was refreshed
    final authStateManager = Provider.of<AuthStateManager>(
      context,
      listen: false,
    );
    final currentToken = authStateManager.currentToken ?? authToken;

    return BrowseServiceFactory.getService(
      instanceType,
      baseUrl,
      currentToken,
      tokenRefreshCallback:
          instanceType.toLowerCase() == 'angora'
              ? _createTokenRefreshCallback()
              : null,
    );
  }

  /// Set offline mode
  void setOfflineMode(bool offline) {
    if (_isOffline != offline) {
      _isOffline = offline;
      if (_isOffline) {
        _hasMoreItems = false; // No pagination in offline mode
      }
      notifyListeners();
    }
  }

  int _folderRequest = 0;
  String? pageError;

  bool _isCurrent(int request) => !_disposed && request == _folderRequest;

  BrowseItem get _rootItem => BrowseItem(
    id: 'root',
    name: 'Root',
    type: 'folder',
    isDepartment: instanceType.toLowerCase() == 'angora',
  );

  Future<void> loadMoreItems() async {
    if (_disposed ||
        !_hasMoreItems ||
        isLoading ||
        _isLoadingMore ||
        _isOffline) {
      return;
    }
    final request = _folderRequest;
    final folder = currentFolder ?? _rootItem;
    final nextPage = _currentPage + 1;
    _isLoadingMore = true;
    pageError = null;
    _notifyListeners();
    try {
      final page = await _getBrowseService().getChildren(
        folder,
        skipCount: nextPage * _itemsPerPage,
        maxItems: _itemsPerPage,
      );
      if (!_isCurrent(request) || _isOffline) return;
      _allItems = [..._allItems, ...page];
      _currentPage = nextPage;
      _hasMoreItems = page.length >= _itemsPerPage;
      _applyFilterAndSort();
    } catch (e) {
      if (!_isCurrent(request) || _isOffline) return;
      EVLogger.error('Failed to load more items', e);
      pageError = 'Couldn’t load more items.';
    } finally {
      if (_isCurrent(request)) {
        _isLoadingMore = false;
        _notifyListeners();
      }
    }
  }

  void setLoading(bool loading) {
    isLoading = loading;
    _notifyListeners();
  }

  Future<void> loadFolderContents(BrowseItem folder) => _loadFolder(folder);

  bool get isLoadingMore => _isLoadingMore;
  bool get hasMoreItems => _hasMoreItems;

  // Filter and sort getters
  FilterSortOptions get filterSortOptions => _filterSortOptions;
  bool get hasActiveFilters => _filterSortOptions.hasActiveFilters;

  /// Sets filter and sort options and applies them to items
  void setFilterSortOptions(FilterSortOptions options) {
    _filterSortOptions = options;
    _applyFilterAndSort();
    _notifyListeners();
  }

  /// Applies current filter and sort options to items
  void _applyFilterAndSort() {
    // _allItems is the unfiltered source of truth, including empty folders.
    // Falling back to `items` when _allItems is empty re-shows the previous
    // folder after navigating into a newly created (empty) folder.
    if (_allItems.isEmpty) {
      items = [];
      EVLogger.productionLog('_applyFilterAndSort: No items to filter/sort');
      return;
    }

    EVLogger.productionLog(
      '_applyFilterAndSort: Applying filters/sort to ${_allItems.length} items (using _allItems as source)',
    );
    final filteredSorted = FilterSortService.applyFilterAndSort(
      _allItems,
      _filterSortOptions,
    );
    EVLogger.productionLog(
      '_applyFilterAndSort: Result has ${filteredSorted.length} items',
    );
    items = filteredSorted;
  }

  Future<void> loadDepartments() {
    navigationStack.clear();
    return _loadFolder(null);
  }

  Future<void> navigateToFolder(BrowseItem folder) {
    final previous = currentFolder;
    if (previous?.id == 'root') {
      navigationStack.clear();
    } else if (previous != null && previous.id != folder.id) {
      navigationStack.add(previous);
    }
    return _loadFolder(folder);
  }

  Future<void> _loadFolder(BrowseItem? folder) async {
    if (_disposed) return;
    final request = ++_folderRequest;
    currentFolder = folder;
    isLoading = true;
    _isLoadingMore = false;
    _hasMoreItems = false;
    _currentPage = 0;
    _allItems = [];
    items = [];
    errorMessage = null;
    pageError = null;
    _notifyListeners();
    try {
      final offline = await _resolveOfflineState();
      if (!_isCurrent(request)) return;
      final page =
          offline
              ? await _offlineManager.getOfflineItems(folder?.id)
              : await _getBrowseService().getChildren(
                folder ?? _rootItem,
                skipCount: 0,
                maxItems: _itemsPerPage,
              );
      if (!_isCurrent(request)) return;
      _isOffline = offline;
      _allItems = page;
      final angoraRoot =
          folder == null && instanceType.toLowerCase() == 'angora';
      _hasMoreItems = !offline && !angoraRoot && page.length >= _itemsPerPage;
      _applyFilterAndSort();
    } catch (e) {
      if (!_isCurrent(request)) return;
      EVLogger.error('Failed to load folder contents', e);
      errorMessage = 'Couldn’t load folder contents.';
    } finally {
      if (_isCurrent(request)) {
        isLoading = false;
        _notifyListeners();
      }
    }
  }

  /// Navigates to a specific point in breadcrumb
  void navigateToBreadcrumb(int index) {
    final targetFolder = navigationStack[index];
    final newStack = navigationStack.sublist(0, index);

    navigationStack = newStack;
    loadFolderContents(targetFolder);
  }

  /// Properly clean up resources when controller is no longer needed
  @override
  void dispose() {
    _disposed = true; // Mark as disposed
    // Cancel any ongoing network requests
    _cancelToken?.cancel("Controller disposed");

    // No need to dispose debouncer in newer versions of the package
    // If using an older version that requires disposal, uncomment:
    // _debouncer.dispose();

    _debounceTimer?.cancel();
    super.dispose();
  }

  // Add this method to check if an item is available offline
  Future<bool> isItemAvailableOffline(String itemId) async {
    if (_offlineItems.contains(itemId)) {
      return true;
    }
    final isAvailable = await _offlineManager.isItemOffline(itemId);
    if (isAvailable) {
      _offlineItems.add(itemId);
    }
    return isAvailable;
  }

  // Add this method to toggle offline availability
  Future<void> toggleOfflineAvailability(BrowseItem item) async {
    try {
      final isAvailable = await isItemAvailableOffline(item.id);

      if (isAvailable) {
        // Remove from offline
        await _offlineManager.removeOffline(item.id);
        _offlineItems.remove(item.id);
      } else {
        // Add to offline
        await _offlineManager.keepOffline(item);
        _offlineItems.add(item.id);
      }

      // Notify listeners of the change
      onStateChanged?.call();
    } catch (e) {
      EVLogger.error('Error toggling offline availability', e);
      rethrow;
    }
  }

  void _initConnectivityListener() {
    _offlineManager.onConnectivityChanged.listen((result) {
      final isOffline = result;

      // Debounce connectivity changes to prevent rapid state updates
      _debounceTimer?.cancel();
      _debounceTimer = Timer(const Duration(seconds: 2), () async {
        if (isOffline != _isOffline) {
          _isOffline = isOffline;
          notifyListeners();

          // If we're offline, load offline content
          if (_isOffline) {
            await _loadOfflineContent();
          }
        }
      });
    });

    // Initial check
    _checkOfflineState();
  }

  Future<void> _checkOfflineState() async {
    final result = await _connectivity.checkConnectivity();
    // Only consider ConnectivityResult.none as offline
    // ConnectivityResult.other can be VPN connections and should not be treated as offline
    _isOffline = result.contains(ConnectivityResult.none);

    notifyListeners();

    if (_isOffline) {
      await _loadOfflineContent();
    }
  }

  Future<void> _loadOfflineContent() async {
    // Implementation of _loadOfflineContent method
  }

  /// Handles back navigation
  /// Returns true if back navigation was handled, false otherwise
  bool handleBackNavigation() {
    // If we have a navigation stack, go back
    if (navigationStack.isNotEmpty) {
      final previousFolder = navigationStack.removeLast();

      // Load the previous folder's contents
      loadFolderContents(previousFolder);
      return true;
    }

    // If we're not at the root level, go to root
    if (currentFolder != null && currentFolder!.id != 'root') {
      loadDepartments();
      return true;
    }

    return false;
  }
}
