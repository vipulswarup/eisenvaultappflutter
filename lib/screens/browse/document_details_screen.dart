import 'package:eisenvaultappflutter/models/browse_item.dart';
import 'package:eisenvaultappflutter/services/document/document_version_service.dart';
import 'package:eisenvaultappflutter/widgets/file_type_icon.dart';
import 'package:eisenvaultappflutter/models/upload/batch_upload_models.dart';
import 'package:eisenvaultappflutter/services/upload/angora/angora_upload_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

class DocumentDetailsScreen extends StatefulWidget {
  const DocumentDetailsScreen({
    super.key,
    required this.document,
    required this.folderPath,
    required this.versions,
    required this.openCurrent,
    required this.openVersion,
    this.sidePanel = false,
    this.canUploadVersion,
    this.uploadVersion,
    this.manageCheckout,
  });

  final BrowseItem document;
  final List<String> folderPath;
  final DocumentVersionService versions;
  final Future<void> Function() openCurrent;
  final Future<void> Function(DocumentVersion) openVersion;
  final bool sidePanel;
  final Future<bool>? canUploadVersion;
  final Future<void> Function(XFile, String, void Function(UploadProgress))?
  uploadVersion;
  final Future<void> Function()? manageCheckout;

  @override
  State<DocumentDetailsScreen> createState() => _DocumentDetailsScreenState();
}

class _DocumentDetailsScreenState extends State<DocumentDetailsScreen> {
  final _history = <DocumentVersion>[];
  int _nextPage = 1;
  bool _hasMore = true;
  bool _loading = false;
  bool _opening = false;
  bool _loadFailed = false;
  bool _handlingVersion = false;
  bool _sendingVersion = false;
  bool _completionUnconfirmed = false;
  UploadProgress? _progress;
  String? _versionMessage;

  bool get _versionActionsDisabled => _loading || _opening || _handlingVersion;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final result = await widget.versions.list(
        widget.document.id,
        page: _nextPage,
      );
      if (!mounted) return;
      setState(() {
        final existing = _history.map((version) => version.id).toSet();
        _history.addAll(
          result.versions.where((version) => existing.add(version.id)),
        );
        _hasMore = result.hasMore;
        _nextPage++;
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(Future<void> Function() action) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _reloadHistory() async {
    if (!mounted) return;
    setState(() {
      _history.clear();
      _nextPage = 1;
      _hasMore = true;
    });
    await _loadHistory();
  }

  Future<void> _uploadNewVersion() async {
    if (_versionActionsDisabled || _completionUnconfirmed) return;
    setState(() {
      _handlingVersion = true;
      _versionMessage = null;
    });
    try {
      final selected = await openFile();
      if (selected == null || !mounted) return;
      if (path.extension(selected.name).toLowerCase() !=
          path.extension(widget.document.name).toLowerCase()) {
        setState(
          () =>
              _versionMessage =
                  'Choose a file with the same extension as the current document.',
        );
        return;
      }
      if (await selected.length() == 0) {
        if (mounted)
          setState(() => _versionMessage = 'Choose a file that isn’t empty.');
        return;
      }
      if (!mounted) return;
      var note = '';
      final confirmed = await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: const Text('Upload new version'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Use ${selected.name} as the next version of ${widget.document.name}. The previous version stays in history.',
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      decoration: const InputDecoration(
                        labelText: 'Version note (optional)',
                      ),
                      onChanged: (value) => note = value,
                      maxLines: 3,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Upload version'),
                ),
              ],
            ),
      );
      if (confirmed != true || !mounted) return;
      setState(() {
        _sendingVersion = true;
        _progress = null;
      });
      await widget.uploadVersion!(selected, note.trim(), (progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (!mounted) return;
      setState(() => _versionMessage = 'New version uploaded.');
      await _reloadHistory();
    } on AngoraVersionUploadUnconfirmed {
      if (!mounted) return;
      setState(() {
        _completionUnconfirmed = true;
        _versionMessage =
            'The server didn’t confirm the upload. Check version history before trying again.';
      });
      await _reloadHistory();
    } catch (_) {
      if (mounted)
        setState(
          () => _versionMessage = 'Couldn’t upload the new version. Try again.',
        );
    } finally {
      if (mounted) {
        setState(() {
          _handlingVersion = false;
          _sendingVersion = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _openCheckout() async {
    if (_versionActionsDisabled) return;
    await _open(widget.manageCheckout!);
    await _reloadHistory();
  }

  double? get _uploadFraction {
    final progress = _progress;
    if (progress == null ||
        progress.totalBytes <= 0 ||
        progress.uploadedBytes >= progress.totalBytes)
      return null;
    return progress.uploadedBytes / progress.totalBytes;
  }

  String? _date(BuildContext context, String? value) {
    if (value == null || value.isEmpty) return null;
    final date = DateTime.tryParse(value);
    return date == null
        ? value
        : MaterialLocalizations.of(context).formatMediumDate(date.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.document;
    final theme = Theme.of(context);
    final current = _history.where((version) => version.isCurrent).firstOrNull;
    final modified = _date(context, current?.date ?? item.modifiedDate);
    final modifiedBy = current?.author ?? item.modifiedBy;
    return PopScope(
      canPop: !_sendingVersion,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Document details'),
          leading:
              widget.sidePanel
                  ? IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed:
                        _sendingVersion
                            ? null
                            : () => Navigator.of(context).pop(),
                  )
                  : null,
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FileTypeIcon.forItem(item),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SelectableText(
                      item.name,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Location', style: theme.textTheme.labelLarge),
              SelectableText(widget.folderPath.join(' / ')),
              if (modified != null ||
                  modifiedBy?.trim().isNotEmpty == true) ...[
                const SizedBox(height: 12),
                Text(
                  [
                    if (modified != null) 'Modified $modified',
                    if (modifiedBy?.trim().isNotEmpty == true) modifiedBy!,
                  ].join(' · '),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
              if (item.description?.trim().isNotEmpty == true) ...[
                const SizedBox(height: 12),
                SelectableText(item.description!),
              ],
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed:
                      _opening || _handlingVersion
                          ? null
                          : () => _open(widget.openCurrent),
                  icon: const Icon(Icons.visibility_outlined),
                  label: const Text('Preview current document'),
                ),
              ),
              if (widget.uploadVersion != null)
                FutureBuilder<bool>(
                  future: widget.canUploadVersion,
                  builder:
                      (context, snapshot) =>
                          snapshot.data == true
                              ? Align(
                                alignment: Alignment.centerLeft,
                                child: OutlinedButton.icon(
                                  onPressed:
                                      _versionActionsDisabled ||
                                              _completionUnconfirmed
                                          ? null
                                          : _uploadNewVersion,
                                  icon: const Icon(Icons.upload_file),
                                  label: const Text('Upload new version'),
                                ),
                              )
                              : const SizedBox.shrink(),
                ),
              if (widget.manageCheckout != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _versionActionsDisabled ? null : _openCheckout,
                    icon: const Icon(Icons.lock_outline),
                    label: const Text('Check out / check in'),
                  ),
                ),
              if (_sendingVersion)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: LinearProgressIndicator(
                    value: _uploadFraction,
                    semanticsLabel: 'Uploading new version',
                  ),
                ),
              if (_versionMessage case final message?) Text(message),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Divider(),
              ),
              Text('Version history', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              if (!_loading && !_loadFailed && _history.isEmpty)
                const Text('No version history available.'),
              for (final version in _history)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Version ${version.label}${version.isCurrent ? ' · Current' : ''}',
                  ),
                  subtitle: Text(
                    [
                      if (_date(context, version.date) case final date?) date,
                      if (version.author?.isNotEmpty == true) version.author!,
                      if (version.comment?.trim().isNotEmpty == true)
                        version.comment!,
                    ].join('\n'),
                  ),
                  trailing:
                      version.isCurrent
                          ? null
                          : IconButton(
                            tooltip: 'Preview version ${version.label}',
                            onPressed:
                                _opening || _handlingVersion
                                    ? null
                                    : () => _open(
                                      () => widget.openVersion(version),
                                    ),
                            icon: const Icon(Icons.visibility_outlined),
                          ),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: 'Loading version history',
                    ),
                  ),
                )
              else if (_loadFailed || _hasMore)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_loadFailed)
                        const Text('Couldn’t load version history.'),
                      TextButton(
                        onPressed:
                            _handlingVersion || _opening ? null : _loadHistory,
                        child: Text(
                          _loadFailed
                              ? 'Retry version history'
                              : 'Load more versions',
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
