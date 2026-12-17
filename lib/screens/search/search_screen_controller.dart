import '../../models/browse_item.dart';
import '../../services/search/search_service.dart';
import '../../services/search/search_service_factory.dart';
import '../../utils/logger.dart';

class SearchScreenController {
  final String baseUrl;
  final String authToken;
  final String instanceType;
  final Function() onStateChanged;

  // State variables
  bool _isLoading = false;
  List<BrowseItem> _results = [];
  bool _hasSearched = false;
  String _sortBy = 'name';
  bool _sortAscending = true;
  String _lastQuery = '';
  static const _pageSize = 50;
  int _request = 0;
  int _offset = 0;
  bool hasMore = false;
  bool isLoadingMore = false;
  String? error;
  String get query => _lastQuery;

  // Getter for state variables
  bool get isLoading => _isLoading;
  List<BrowseItem> get results => _results;
  bool get hasSearched => _hasSearched;
  bool get hasResults => _results.isNotEmpty;
  String get sortBy => _sortBy;
  bool get sortAscending => _sortAscending;

  // Late initialize search service
  late final SearchService _searchService;

  SearchScreenController({
    required this.baseUrl,
    required this.authToken,
    required this.instanceType,
    required this.onStateChanged,
  }) {
    // Initialize search service - pass parameters as positional arguments
    _searchService = SearchServiceFactory.getService(
      instanceType,
      baseUrl,
      authToken,
    );
  }

  Future<void> search(String query) async {
    if (query.trim().isEmpty) return;
    _lastQuery = query.trim();
    _offset = 0;
    _results = [];
    hasMore = false;
    await _loadPage(append: false);
  }

  Future<void> loadMore() async {
    if (hasMore && !_isLoading && !isLoadingMore) {
      await _loadPage(append: true);
    }
  }

  Future<void> retry() => _offset == 0 ? search(_lastQuery) : loadMore();

  Future<void> _loadPage({required bool append}) async {
    final request = ++_request;
    error = null;
    _isLoading = !append;
    isLoadingMore = append;
    onStateChanged();
    try {
      final page = await _searchService.search(
        query: _lastQuery,
        sortBy: _sortBy,
        sortAscending: _sortAscending,
        maxItems: _pageSize,
        skipCount: _offset,
      );
      if (request != _request) return;
      _results = [..._results, ...page];
      _offset += page.length;
      hasMore = page.length == _pageSize;
    } catch (e) {
      if (request != _request) return;
      EVLogger.error('Error performing search', e);
      error = 'Search couldn’t load results. Please try again.';
    } finally {
      if (request == _request) {
        _hasSearched = true;
        _isLoading = false;
        isLoadingMore = false;
        onStateChanged();
      }
    }
  }

  void clearResults() {
    _request++;
    _results = [];
    _hasSearched = false;
    _isLoading = false;
    isLoadingMore = false;
    hasMore = false;
    error = null;
    _lastQuery = '';
    onStateChanged();
  }

  void updateSort(String sortBy, bool isAscending) {
    _sortBy = sortBy;
    _sortAscending = isAscending;
    if (_lastQuery.isNotEmpty) search(_lastQuery);
  }

  void dispose() {
    _request++;
  }
}
