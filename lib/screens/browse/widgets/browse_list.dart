import 'package:flutter/material.dart';
import 'package:eisenvaultappflutter/constants/colors.dart';
import 'package:eisenvaultappflutter/models/browse_item.dart';
import 'package:eisenvaultappflutter/screens/browse/widgets/browse_list_item.dart';

class BrowseList extends StatefulWidget {
  final List<BrowseItem> items;
  final bool isLoading;
  final String? errorMessage;
  final String? pageError;
  final Function(BrowseItem) onItemTap;
  final Function(BrowseItem) onItemLongPress;
  final bool isOffline;
  final bool isInSelectionMode;
  final Set<String> selectedItems;
  final Function(String, bool) onItemSelectionChanged;
  final VoidCallback? onLoadMore;
  final bool isLoadingMore;
  final bool hasMoreItems;

  const BrowseList({
    super.key,
    required this.items,
    required this.isLoading,
    this.errorMessage,
    this.pageError,
    required this.onItemTap,
    required this.onItemLongPress,
    required this.isOffline,
    this.isInSelectionMode = false,
    this.selectedItems = const {},
    required this.onItemSelectionChanged,
    this.onLoadMore,
    this.isLoadingMore = false,
    this.hasMoreItems = false,
  });

  @override
  State<BrowseList> createState() => _BrowseListState();
}

class _BrowseListState extends State<BrowseList> {
  late ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      if (widget.hasMoreItems &&
          !widget.isLoadingMore &&
          widget.pageError == null) {
        widget.onLoadMore?.call();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (widget.errorMessage != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.error_outline,
              color: EVColors.statusError,
              size: 48,
            ),
            const SizedBox(height: 16),
            Text(
              widget.errorMessage!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: EVColors.statusError),
            ),
          ],
        ),
      );
    }

    if (widget.items.isEmpty && !widget.hasMoreItems) {
      return const Center(
        child: Text(
          'No items found',
          style: TextStyle(color: EVColors.textFieldHint),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 96),
      controller: _scrollController,
      itemCount: widget.items.length + (widget.hasMoreItems ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == widget.items.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child:
                  widget.isLoadingMore
                      ? const CircularProgressIndicator()
                      : Column(
                        children: [
                          if (widget.pageError != null) Text(widget.pageError!),
                          TextButton(
                            onPressed: widget.onLoadMore,
                            child: Text(
                              widget.pageError == null ? 'Load more' : 'Retry',
                            ),
                          ),
                        ],
                      ),
            ),
          );
        }
        final item = widget.items[index];
        final isSelected = widget.selectedItems.contains(item.id);
        return BrowseListItem(
          item: item,
          onTap: () {
            if (widget.isInSelectionMode) {
              widget.onItemSelectionChanged(item.id, !isSelected);
            } else {
              widget.onItemTap(item);
            }
          },
          onDoubleTap: () {
            if (widget.isInSelectionMode) {
              widget.onItemSelectionChanged(item.id, !isSelected);
            } else {
              widget.onItemTap(item);
            }
          },
          onLongPress: () {
            if (!widget.isInSelectionMode) {
              widget.onItemLongPress(item);
            }
          },
          isSelected: isSelected,
          showSelectionCheckbox: widget.isInSelectionMode,
          onSelectionChanged:
              (selected) => widget.onItemSelectionChanged(item.id, selected),
        );
      },
    );
  }
}
