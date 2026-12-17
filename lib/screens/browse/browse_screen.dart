import 'package:eisenvaultappflutter/constants/colors.dart';
import 'package:eisenvaultappflutter/models/browse_item.dart';
import 'package:eisenvaultappflutter/screens/browse/browse_screen_controller.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/auth_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/batch_delete_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/delete_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/folder_creation_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/media_upload_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/rename_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/file_tap_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/checkout_screen.dart';
import 'package:eisenvaultappflutter/screens/browse/document_details_screen.dart';
import 'package:eisenvaultappflutter/services/document/document_service.dart';
import 'package:eisenvaultappflutter/services/document/document_version_service.dart';
import 'package:eisenvaultappflutter/services/permissions/angora_permission_service.dart';
import 'package:eisenvaultappflutter/services/upload/angora/angora_upload_service.dart';
import 'package:eisenvaultappflutter/services/document/classic_checkout_service.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/search_navigation_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/handlers/upload_navigation_handler.dart';
import 'package:eisenvaultappflutter/screens/browse/widgets/browse_app_bar.dart';
import 'package:eisenvaultappflutter/screens/browse/widgets/browse_drawer.dart';
import 'package:eisenvaultappflutter/screens/browse/widgets/browse_list.dart';
import 'package:eisenvaultappflutter/screens/browse/widgets/browse_navigation.dart';
import 'package:eisenvaultappflutter/screens/browse/widgets/download_progress_indicator.dart';
import 'package:eisenvaultappflutter/screens/browse/widgets/filter_sort_dialog.dart';
import 'package:eisenvaultappflutter/screens/signing/signing_webview_screen.dart';
import 'package:eisenvaultappflutter/services/filter_sort/filter_sort_service.dart';
import 'package:eisenvaultappflutter/services/favorites/favorites_service.dart';
import 'package:eisenvaultappflutter/services/delete/delete_service.dart';
import 'package:eisenvaultappflutter/services/rename/rename_service.dart';
import 'package:eisenvaultappflutter/services/signing/ess_signing_service.dart';
import 'package:eisenvaultappflutter/services/signing/signing_callback_detector.dart';
import 'package:eisenvaultappflutter/services/signing/signing_eligibility.dart';
import 'package:eisenvaultappflutter/services/signing/signing_service.dart';
import 'package:eisenvaultappflutter/services/offline/download_manager.dart';
import 'package:eisenvaultappflutter/services/offline/offline_manager.dart';
import 'package:eisenvaultappflutter/services/auth/auth_state_manager.dart';
import 'package:eisenvaultappflutter/utils/logger.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../workflows/start_workflow_screen.dart';
import '../../services/workflows/alfresco_workflow_service.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:eisenvaultappflutter/screens/browse/components/action_button_builder.dart';

/// BrowseScreen handles online browsing of the repository content.
class BrowseScreen extends StatefulWidget {
  final String baseUrl;
  final String authToken;
  final String firstName;
  final String instanceType;
  final String customerHostname;
  final BrowseItem? initialFolder;

  const BrowseScreen({
    super.key,
    required this.baseUrl,
    required this.authToken,
    required this.firstName,
    required this.instanceType,
    required this.customerHostname,
    this.initialFolder,
  });

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  BrowseScreenController? _controller;
  late FileTapHandler _fileTapHandler;
  late AuthHandler _authHandler;
  late DeleteHandler _deleteHandler;
  late DeleteService _deleteService;
  late RenameHandler _renameHandler;
  late RenameService _renameService;
  late BatchDeleteHandler _batchDeleteHandler;
  late UploadNavigationHandler _uploadHandler;
  late SearchNavigationHandler _searchHandler;

  OfflineManager? _offlineManager;
  FavoritesService? _favoritesService;
  bool _isSigningProgressShown = false;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  Future<bool> _isItemFavorite(String itemId) async {
    if (_favoritesService == null) {
      final authStateManager = Provider.of<AuthStateManager>(
        context,
        listen: false,
      );
      final username = authStateManager.username ?? '';
      final accountId = FavoritesService.generateAccountId(
        username,
        widget.baseUrl,
      );
      _favoritesService = await FavoritesService.getInstance(
        accountId: accountId,
      );
    }
    return await _favoritesService!.isFavorite(itemId);
  }

  Future<void> _toggleFavorite(BrowseItem item) async {
    if (_favoritesService == null) {
      final authStateManager = Provider.of<AuthStateManager>(
        context,
        listen: false,
      );
      final username = authStateManager.username ?? '';
      final accountId = FavoritesService.generateAccountId(
        username,
        widget.baseUrl,
      );
      _favoritesService = await FavoritesService.getInstance(
        accountId: accountId,
      );
    }
    final isFavorite = await _favoritesService!.isFavorite(item.id);
    if (isFavorite) {
      await _favoritesService!.removeFavorite(item.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Removed from favourites'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } else {
      await _favoritesService!.addFavorite(item);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Added to favourites'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
    if (mounted) {
      setState(() {});
    }
  }

  // A helper method to log the current folder state for debugging purposes
  // This method is called after the current folder is refreshed
  void _logCurrentFolderState() {}

  Future<void> _refreshCurrentFolder() async {
    if (!mounted) return;
    if (_controller?.currentFolder != null) {
      await _controller!.loadFolderContents(_controller!.currentFolder!);
      _logCurrentFolderState(); // Log after refresh
    } else {
      await _controller!.loadDepartments();
    }
  }

  @override
  void initState() {
    super.initState();
    _initializeComponents();
  }

  Future<void> _initializeComponents() async {
    EVLogger.productionLog('=== BROWSE SCREEN - INITIALIZING COMPONENTS ===');
    EVLogger.productionLog('Base URL: ${widget.baseUrl}');
    EVLogger.productionLog(
      'Auth Token: ${widget.authToken.isNotEmpty ? "Present (${widget.authToken.length} chars)" : "EMPTY"}',
    );
    EVLogger.productionLog('Instance Type: ${widget.instanceType}');
    EVLogger.productionLog('Customer Hostname: ${widget.customerHostname}');

    // Initialize favorites service with account-specific ID
    final authStateManager = Provider.of<AuthStateManager>(
      context,
      listen: false,
    );
    _offlineManager = await OfflineManager.createDefault(
      requireCredentials: false,
    );

    final username = authStateManager.username ?? '';
    final accountId = FavoritesService.generateAccountId(
      username,
      widget.baseUrl,
    );
    _favoritesService = await FavoritesService.getInstance(
      accountId: accountId,
    );

    EVLogger.productionLog('Offline manager created');

    if (!mounted) return;

    _controller = BrowseScreenController(
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      instanceType: widget.instanceType,
      onStateChanged: () {
        if (mounted) setState(() {});
      },
      context: context,
      scaffoldKey: _scaffoldKey,
      offlineManager: _offlineManager!,
    );
    EVLogger.productionLog('Browse screen controller created');

    _deleteService = DeleteService(
      repositoryType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      customerHostname: widget.customerHostname,
    );

    _deleteHandler = DeleteHandler(
      context: context,
      repositoryType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      deleteService: _deleteService,
      onDeleteSuccess: () {
        _refreshCurrentFolder();
      },
    );

    _renameService = RenameService(
      repositoryType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      customerHostname: widget.customerHostname,
    );

    _renameHandler = RenameHandler(
      context: context,
      repositoryType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      renameService: _renameService,
      onRenameSuccess: () {
        _refreshCurrentFolder();
      },
    );

    _batchDeleteHandler = BatchDeleteHandler(
      context: context,
      instanceType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      deleteService: _deleteService,
      getSelectedItems: () => _controller?.getSelectedBrowseItems() ?? [],
      onDeleteSuccess: () {
        _refreshCurrentFolder();
      },
      clearSelectionMode: () {
        _controller?.exitSelectionMode();
      },
    );

    _fileTapHandler = FileTapHandler(
      context: context,
      instanceType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      offlineManager: _offlineManager!,
      angoraBaseService: _controller!.angoraBaseService,
    );

    _authHandler = AuthHandler(
      context: context,
      instanceType: widget.instanceType,
      baseUrl: widget.baseUrl,
    );

    _uploadHandler = UploadNavigationHandler(
      context: context,
      instanceType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      refreshCurrentFolder: _refreshCurrentFolder,
      controller: _controller!,
    );

    _searchHandler = SearchNavigationHandler(
      context: context,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      instanceType: widget.instanceType,
      navigateToFolder: _controller!.navigateToFolder,
      openDocument: (document) {
        _fileTapHandler.handleFileTap(document);
      },
    );

    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _cameraUploadHandler().recoverInterruptedCameraUpload();
      });
    }
    EVLogger.productionLog('Calling loadDepartments() on controller...');
    if (widget.initialFolder != null) {
      // Wait for the next frame to ensure controller is fully initialized
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        // Wait a bit to ensure controller is fully ready
        await Future.delayed(const Duration(milliseconds: 300));
        if (mounted && _controller != null) {
          try {
            EVLogger.productionLog(
              'Navigating to initial folder: ${widget.initialFolder!.name} (${widget.initialFolder!.id})',
            );
            await _controller!.navigateToFolder(widget.initialFolder!);
          } catch (e) {
            EVLogger.error('Error navigating to initial folder', e);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Error loading folder: ${e.toString()}'),
                  backgroundColor: EVColors.statusError,
                ),
              );
              // Fallback to loading departments
              _controller?.loadDepartments();
            }
          }
        }
      });
    } else {
      _controller?.loadDepartments();
    }
  }

  Future<void> _showFilterSortDialog() async {
    if (_controller == null) return;

    final result = await showDialog<FilterSortOptions>(
      context: context,
      builder:
          (context) =>
              FilterSortDialog(initialOptions: _controller!.filterSortOptions),
    );

    if (result != null && mounted) {
      _controller?.setFilterSortOptions(result);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_controller == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= 1100 &&
            MediaQuery.textScalerOf(context).scale(1) <= 1.4;
        Widget navigation({bool persistent = false}) => BrowseDrawer(
          firstName: widget.firstName,
          baseUrl: widget.baseUrl,
          authToken: widget.authToken,
          instanceType: widget.instanceType,
          customerHostname: widget.customerHostname,
          onLogoutTap: () => _authHandler.showLogoutConfirmation(),
          offlineManager: _offlineManager!,
          persistent: persistent,
        );
        final workspace = Scaffold(
          key: _scaffoldKey,
          backgroundColor: EVColors.screenBackground,
          appBar: BrowseAppBar(
            showMenuButton: !wide,
            onDrawerOpen: () => _scaffoldKey.currentState?.openDrawer(),
            onSearchTap: () => _searchHandler.navigateToSearch(),
            onLogoutTap: () => _authHandler.showLogoutConfirmation(),
            showBackButton:
                _controller?.currentFolder != null &&
                _controller?.currentFolder?.id != 'root',
            onBackPressed: _controller?.handleBackNavigation,
            isOfflineMode: _controller?.isOffline ?? false,
            isInSelectionMode: _controller?.isInSelectionMode ?? false,
            onSelectionModeToggle: () => _controller?.toggleSelectionMode(),
            onFilterSortTap: _showFilterSortDialog,
            hasActiveFilters: _controller?.hasActiveFilters ?? false,
          ),
          drawer: wide || _offlineManager == null ? null : navigation(),
          body: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.all(wide ? 24 : 8),
              child: Stack(
                children: [
                  // Main content
                  Column(
                    children: [
                      if (_controller?.isOffline ?? false)
                        Container(
                          width: double.infinity,
                          color: EVColors.offlineBackground,
                          padding: const EdgeInsets.symmetric(
                            vertical: 8,
                            horizontal: 16,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.offline_pin,
                                color: EVColors.offlineIndicator,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Offline Mode - Showing offline content only',
                                  style: const TextStyle(
                                    color: EVColors.offlineText,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _controller!.currentFolder?.name ??
                                        'Your workspace',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _controller!.isInSelectionMode
                                        ? '${_controller!.selectedItemCount} selected'
                                        : 'Browse and manage your documents',
                                    style: const TextStyle(
                                      color: EVColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed:
                                  _controller!.isLoading
                                      ? null
                                      : _refreshCurrentFolder,
                              tooltip: 'Refresh',
                              icon: const Icon(Icons.refresh),
                            ),
                          ],
                        ),
                      ),
                      BrowseNavigation(
                        onHomeTap: () {
                          _controller?.loadDepartments();
                        },
                        onBreadcrumbTap: (index) {
                          _controller?.navigateToBreadcrumb(index);
                        },
                        currentFolderName: _controller?.currentFolder?.name,
                        navigationStack: _controller?.navigationStack ?? [],
                        currentFolder: _controller?.currentFolder,
                      ),
                      Expanded(
                        child:
                            _controller == null
                                ? const Center(
                                  child: CircularProgressIndicator(),
                                )
                                : BrowseList(
                                  items: _controller!.items,
                                  isLoading: _controller!.isLoading,
                                  errorMessage: _controller!.errorMessage,
                                  pageError: _controller!.pageError,
                                  onItemTap: _handleItemTap,
                                  onItemLongPress: _handleItemLongPress,
                                  isOffline: _controller!.isOffline,
                                  isInSelectionMode:
                                      _controller!.isInSelectionMode,
                                  selectedItems: _controller!.selectedItems,
                                  onItemSelectionChanged: (itemId, selected) {
                                    _controller!.toggleItemSelection(itemId);
                                  },
                                  onLoadMore: _controller!.loadMoreItems,
                                  isLoadingMore: _controller!.isLoadingMore,
                                  hasMoreItems: _controller!.hasMoreItems,
                                ),
                      ),
                    ],
                  ),
                  // Modal download progress overlay (always above all content)
                  const DownloadProgressIndicator(),
                ],
              ),
            ),
          ),
          floatingActionButton: ActionButtonBuilder.buildFloatingActionButton(
            isInSelectionMode: _controller?.isInSelectionMode ?? false,
            hasSelectedItems: _controller?.selectedItemCount != 0,
            isInFolder:
                _controller?.currentFolder != null &&
                !_controller!.currentFolder!.isDepartment,
            hasWritePermission:
                _controller?.currentFolder?.allowableOperations?.contains(
                  'create',
                ) ??
                false,
            onBatchDelete: () => _batchDeleteHandler.handleBatchDelete(),
            onCreateFolder: _handleCreateFolder,
            onTakePicture: _handleTakePicture,
            onScanDocument: _handleScanDocument,
            onUploadFromGallery: _handleUploadFromGallery,
            onUploadFromFilePicker: _handleUploadFromFilePicker,
            onShowNoPermissionMessage: (message) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(message),
                  backgroundColor: EVColors.statusError,
                ),
              );
            },
          ),
        );
        return Row(
          children: [
            if (wide && _offlineManager != null)
              SizedBox(width: 280, child: navigation(persistent: true)),
            Expanded(child: workspace),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _showDocumentDetails(
    BrowseItem item,
    List<String> folderPath,
    String? parentId,
  ) async {
    final auth = context.read<AuthStateManager>();
    final token =
        auth.baseUrl == widget.baseUrl
            ? auth.currentToken ?? widget.authToken
            : widget.authToken;
    final isAngora = widget.instanceType.toLowerCase() == 'angora';
    final versions = DocumentVersionService(
      baseUrl: widget.baseUrl,
      authToken: token,
      instanceType: widget.instanceType,
      customerHostname: widget.customerHostname,
    );
    final documents = DocumentServiceFactory.getService(
      isAngora ? 'Angora' : 'Alfresco',
      widget.baseUrl,
      token,
    );
    final canTargetVersion = isAngora && parentId != null && parentId != 'root';
    final canUploadVersion =
        canTargetVersion
            ? AngoraPermissionService(widget.baseUrl, token)
                .getNodePermissions(item.id)
                .timeout(const Duration(seconds: 8))
                .then(
                  (permissions) =>
                      permissions['edit_document_content'] == true ||
                      permissions['allow_editing_document_content_of_self'] ==
                          true,
                  onError: (Object _) => false,
                )
            : null;
    final username = auth.username ?? '';
    var refreshFolder = false;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    Widget details() => DocumentDetailsScreen(
      document: item,
      folderPath: folderPath,
      versions: versions,
      sidePanel: wide,
      canUploadVersion: canUploadVersion,
      uploadVersion:
          canTargetVersion
              ? (file, note, onProgress) async {
                try {
                  await AngoraUploadService(
                    baseUrl: widget.baseUrl,
                    authToken: token,
                    customerHostname: widget.customerHostname,
                  ).uploadNewVersion(
                    parentFolderId: parentId,
                    documentId: item.id,
                    documentName: item.name,
                    filePath: file.path,
                    comment: note,
                    onProgressUpdate: onProgress,
                  );
                  refreshFolder = true;
                } on AngoraVersionUploadUnconfirmed {
                  refreshFolder = true;
                  rethrow;
                }
              }
              : null,
      manageCheckout:
          !isAngora && username.isNotEmpty
              ? () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder:
                        (_) => CheckoutScreen(
                          item: item,
                          baseUrl: widget.baseUrl,
                          token: token,
                          username: username,
                        ),
                  ),
                );
                refreshFolder = true;
              }
              : null,
      openCurrent:
          () => _fileTapHandler.previewContent(
            item.name,
            () => documents.getDocumentContent(item),
          ),
      openVersion:
          (version) => _fileTapHandler.previewContent(
            version.name?.isNotEmpty == true ? version.name! : item.name,
            () => versions.download(item.id, version.id),
          ),
    );

    if (wide) {
      await showDialog<void>(
        context: context,
        builder:
            (_) => Dialog(
              alignment: Alignment.centerRight,
              insetPadding: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.horizontal(
                  left: Radius.circular(16),
                ),
              ),
              child: SizedBox(
                width: 460,
                height: double.infinity,
                child: details(),
              ),
            ),
      );
    } else {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => details()));
    }
    if (refreshFolder && mounted) await _refreshCurrentFolder();
  }

  Future<void> _handleItemLongPress(BrowseItem item) async {
    if (_controller?.isOffline ?? false) return;

    final parentId = _controller?.currentFolder?.id;
    final folderPath = [
      'Home',
      for (final folder in _controller?.navigationStack ?? <BrowseItem>[])
        if (folder.id != 'root') folder.name,
      if (_controller?.currentFolder case final folder?)
        if (folder.id != 'root') folder.name,
    ];
    final bool isOffline = await _offlineManager!.isItemOffline(item.id);
    final bool isFavorite = await _isItemFavorite(item.id);
    if (!mounted) return;
    final bool canSign = SigningEligibility.isEligible(
      item: item,
      instanceType: widget.instanceType,
      isOnline: !(_controller?.isOffline ?? true),
    );

    showModalBottomSheet(
      context: context,
      builder:
          (sheetContext) => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.type != 'folder' && !item.isDepartment)
                  ListTile(
                    leading: const Icon(Icons.info_outline),
                    title: const Text('Document details'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _showDocumentDetails(item, folderPath, parentId);
                    },
                  ),
                ListTile(
                  leading: Icon(
                    isFavorite ? Icons.star : Icons.star_border,
                    color: isFavorite ? EVColors.iconAmber : EVColors.iconTeal,
                  ),
                  title: Text(
                    isFavorite ? 'Remove from Favourites' : 'Add to Favourites',
                  ),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    await _toggleFavorite(item);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.offline_pin),
                  title: Text(
                    isOffline ? 'Remove from Offline' : 'Keep Offline',
                  ),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    if (isOffline) {
                      await _removeFromOffline(item);
                    } else {
                      await _keepOffline(item);
                    }
                  },
                ),
                if (item.type != 'folder' && !item.isDepartment)
                  ListTile(
                    leading: const Icon(Icons.download),
                    title: Text(
                      [
                            'classic',
                            'alfresco',
                          ].contains(widget.instanceType.toLowerCase())
                          ? 'Open'
                          : 'Download',
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _fileTapHandler.handleFileTap(item);
                    },
                  ),
                if (item.type != 'folder' &&
                    !item.isDepartment &&
                    [
                      'classic',
                      'alfresco',
                    ].contains(widget.instanceType.toLowerCase()))
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: const Text('Check out / check in'),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      final username =
                          context.read<AuthStateManager>().username ?? '';
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder:
                              (_) => CheckoutScreen(
                                item: item,
                                baseUrl: widget.baseUrl,
                                token: widget.authToken,
                                username: username,
                              ),
                        ),
                      );
                      if (mounted) await _refreshCurrentFolder();
                    },
                  ),
                if (canSign)
                  ListTile(
                    leading: const Icon(Icons.draw),
                    title: const Text('ESign with OpenSign'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _handleSignWithOpenSign(item);
                    },
                  ),
                if (item.type != 'folder' &&
                    !item.isDepartment &&
                    [
                      'classic',
                      'alfresco',
                    ].contains(widget.instanceType.toLowerCase()))
                  ListTile(
                    leading: SvgPicture.asset(
                      'assets/icons/workflow_shape.svg',
                      width: 24,
                      height: 24,
                      colorFilter: ColorFilter.mode(
                        Theme.of(context).colorScheme.onSurfaceVariant,
                        BlendMode.srcIn,
                      ),
                    ),
                    title: const Text('Start workflow'),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      final account =
                          context.read<AuthStateManager>().currentAccount;
                      if (account == null) return;
                      final id = await Navigator.of(context).push<String>(
                        MaterialPageRoute(
                          builder:
                              (_) => StartWorkflowScreen(
                                service: AlfrescoWorkflowService(
                                  baseUrl: widget.baseUrl,
                                  authToken: widget.authToken,
                                ),
                                nodeId: item.id,
                                documentName: item.name,
                                accountId: account.id,
                              ),
                        ),
                      );
                      if (mounted && id != null)
                        _showSnackBar('Workflow started successfully.');
                    },
                  ),
                if (item.allowableOperations?.contains('update') == true &&
                    !item.isSystemFolder)
                  ListTile(
                    leading: const Icon(Icons.edit),
                    title: const Text('Rename'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _renameHandler.showRenameDialog(item);
                    },
                  ),
                if (item.canDelete && !item.isSystemFolder)
                  ListTile(
                    leading: const Icon(Icons.delete),
                    title: const Text('Delete'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _deleteHandler.showDeleteConfirmation(item);
                    },
                  ),
              ],
            ),
          ),
    );
  }

  Future<void> _handleSignWithOpenSign(BrowseItem item) async {
    final checkoutService = ClassicCheckoutService(
      widget.baseUrl,
      widget.authToken,
    );
    try {
      final checkout = await checkoutService.getState(item.id);
      if (!mounted) return;
      if (checkout.checkedOut) {
        _showSnackBar(
          'This document is checked out. Check it in or cancel the checkout before signing.',
          isError: true,
        );
        return;
      }
    } catch (error) {
      if (mounted) {
        _showSnackBar(
          'Could not verify checkout status: $error',
          isError: true,
        );
      }
      return;
    } finally {
      checkoutService.dispose();
    }

    if (!mounted) return;
    final authStateManager = Provider.of<AuthStateManager>(
      context,
      listen: false,
    );
    final essBaseUrl = authStateManager.currentAccount?.essBaseUrl;
    final alfrescoTicket = authStateManager.currentAccount?.alfrescoTicket;

    if (essBaseUrl == null || essBaseUrl.trim().isEmpty) {
      _showSnackBar(
        'OpenSign signing is not configured for this account.',
        isError: true,
      );
      return;
    }

    if (alfrescoTicket == null || alfrescoTicket.trim().isEmpty) {
      _showSnackBar(
        'Sign in to this Classic account again to enable mobile signing.',
        isError: true,
      );
      return;
    }

    final signingService = EssSigningService(
      baseUrl: essBaseUrl.trim(),
      alfrescoTicket: alfrescoTicket,
    );
    _showBlockingProgress('Preparing signing session...');

    try {
      final session = await signingService.startSigning(
        document: item,
        repositoryBaseUrl: widget.baseUrl,
        returnUrl: SigningCallbackDetector.defaultReturnUrl,
      );

      if (!mounted) return;
      _hideBlockingProgress();

      final result = await Navigator.of(context).push<SigningWebViewResult>(
        MaterialPageRoute(
          builder:
              (context) => SigningWebViewScreen(
                signingUrl: session.signingUrl,
                sessionId: session.sessionId,
                signingService: signingService,
              ),
        ),
      );

      if (!mounted || result == null) return;
      if (result == SigningWebViewResult.cancelled) {
        _showSnackBar('Signing cancelled.');
        return;
      }
      if (result == SigningWebViewResult.failed) {
        _showSnackBar('Signing could not be completed.', isError: true);
        return;
      }

      await _pollSigningStatus(
        signingService: signingService,
        sessionId: session.sessionId,
      );
    } catch (e) {
      if (mounted) {
        _hideBlockingProgress();
        _showSnackBar(_safeSigningError(e), isError: true);
      }
    }
  }

  Future<void> _pollSigningStatus({
    required SigningService signingService,
    required String sessionId,
  }) async {
    _showBlockingProgress('Checking signed document...');

    try {
      for (var attempt = 0; attempt < 12; attempt++) {
        final status = await signingService.getStatus(sessionId);
        if (!mounted) return;

        if (status.isComplete) {
          _hideBlockingProgress();
          _showSnackBar('Document signed and checked in as a new version.');
          await _refreshCurrentFolder();
          return;
        }
        if (status.isPendingImport) {
          if (attempt < 2) {
            await Future<void>.delayed(const Duration(seconds: 2));
            continue;
          }
          _hideBlockingProgress();
          _showSnackBar(
            'Signing is complete. The signed document is being checked in and will appear shortly.',
          );
          await _refreshCurrentFolder();
          return;
        }
        if (status.isCancelled) {
          _hideBlockingProgress();
          _showSnackBar('Signing cancelled.');
          return;
        }
        if (status.isFailure) {
          _hideBlockingProgress();
          _showSnackBar(
            status.message?.isNotEmpty == true
                ? status.message!
                : 'Signing could not be completed.',
            isError: true,
          );
          return;
        }

        await Future<void>.delayed(const Duration(seconds: 2));
      }

      if (!mounted) return;
      _hideBlockingProgress();
      _showSnackBar(
        'Signing is complete. The signed document is being checked in and will appear shortly.',
      );
      await _refreshCurrentFolder();
    } catch (e) {
      if (mounted) {
        _hideBlockingProgress();
        _showSnackBar(_safeSigningError(e), isError: true);
      }
    }
  }

  void _showBlockingProgress(String message) {
    if (!mounted || _isSigningProgressShown) return;
    _isSigningProgressShown = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder:
          (dialogContext) => PopScope(
            canPop: false,
            child: Center(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      const SizedBox(width: 16),
                      Text(message),
                    ],
                  ),
                ),
              ),
            ),
          ),
    ).whenComplete(() => _isSigningProgressShown = false);
  }

  void _hideBlockingProgress() {
    if (!mounted || !_isSigningProgressShown) return;
    _isSigningProgressShown = false;
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) {
      navigator.pop();
    }
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? EVColors.errorRed : null,
      ),
    );
  }

  String _safeSigningError(Object error) {
    final message = error.toString().replaceFirst('Exception: ', '');
    if (message.contains('http://') ||
        message.contains('https://') ||
        message.toLowerCase().contains('authorization')) {
      return 'Signing could not be completed.';
    }
    return message.isEmpty ? 'Signing could not be completed.' : message;
  }

  Future<void> _removeFromOffline(BrowseItem item) async {
    try {
      final success = await _offlineManager!.removeOffline(item.id);
      if (success) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Removed from offline storage'),
              backgroundColor: EVColors.successGreen,
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Failed to remove from offline storage'),
              backgroundColor: EVColors.errorRed,
            ),
          );
        }
      }
    } catch (e) {
      EVLogger.error('Error removing from offline', e);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${e.toString()}'),
            backgroundColor: EVColors.errorRed,
          ),
        );
      }
    }
  }

  Future<void> _keepOffline(BrowseItem item) async {
    try {
      final downloadManager = Provider.of<DownloadManager>(
        context,
        listen: false,
      );
      await _offlineManager!.keepOffline(
        item,
        downloadManager: downloadManager,
        onError: (message) {
          _showSnackBar(message, isError: true);
        },
      );
    } catch (e) {
      EVLogger.error('Error keeping item offline', e);
      _showSnackBar('Error: ${e.toString()}', isError: true);
    }
  }

  void _handleItemTap(BrowseItem item) {
    if (item.type == 'folder') {
      _controller?.navigateToFolder(item);
    } else {
      _fileTapHandler.handleFileTap(item);
    }
  }

  Future<void> _handleCreateFolder() async {
    final currentFolder = _controller?.currentFolder;
    if (currentFolder == null) return;
    final handler = FolderCreationHandler(
      context: context,
      instanceType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      customerHostname: widget.customerHostname,
      onFolderCreated: _refreshCurrentFolder,
    );
    await handler.showCreateFolderDialog(currentFolder.id);
  }

  MediaUploadHandler _cameraUploadHandler() => MediaUploadHandler(
    context: context,
    cameraCaptureScope:
        '${widget.instanceType}|${widget.baseUrl}|${Provider.of<AuthStateManager>(context, listen: false).username ?? ''}',
    instanceType: widget.instanceType,
    baseUrl: widget.baseUrl,
    authToken: widget.authToken,
    getCurrentFolderId: () => _controller?.currentFolder?.id,
    onUploadComplete: _refreshCurrentFolder,
  );

  void _handleTakePicture() async {
    await _cameraUploadHandler().takePictureAndUpload();
  }

  void _handleScanDocument() async {
    final handler = MediaUploadHandler(
      context: context,
      instanceType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      getCurrentFolderId: () => _controller?.currentFolder?.id,
      onUploadComplete: _refreshCurrentFolder,
    );
    await handler.scanDocumentAndUpload();
  }

  void _handleUploadFromGallery() async {
    final handler = MediaUploadHandler(
      context: context,
      instanceType: widget.instanceType,
      baseUrl: widget.baseUrl,
      authToken: widget.authToken,
      getCurrentFolderId: () => _controller?.currentFolder?.id,
      onUploadComplete: _refreshCurrentFolder,
    );
    await handler.uploadFromGallery();
  }

  void _handleUploadFromFilePicker() {
    _uploadHandler.navigateToUploadScreen();
  }
}
