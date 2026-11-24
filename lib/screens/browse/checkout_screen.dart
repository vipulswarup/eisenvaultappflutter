import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as path;

import '../../models/browse_item.dart';
import '../../services/document/classic_checkout_service.dart';
import '../../services/document/classic_working_copy_store.dart';

class _PendingCheckin {
  const _PendingCheckin({
    required this.filePath,
    required this.comment,
    required this.major,
    required this.workingCopyId,
    required this.workingCopyCreatedAt,
  });

  final String filePath;
  final String comment;
  final bool major;
  final String workingCopyId;
  final String? workingCopyCreatedAt;

  Map<String, Object?> toJson() => {
    'filePath': filePath,
    'comment': comment,
    'major': major,
    'workingCopyId': workingCopyId,
    'workingCopyCreatedAt': workingCopyCreatedAt,
  };

  factory _PendingCheckin.fromJson(Map<String, dynamic> json) =>
      _PendingCheckin(
        filePath: json['filePath'] as String,
        comment: json['comment'] as String,
        major: json['major'] as bool,
        workingCopyId: json['workingCopyId'] as String,
        workingCopyCreatedAt: json['workingCopyCreatedAt'] as String?,
      );
}

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({
    super.key,
    required this.item,
    required this.baseUrl,
    required this.token,
    required this.username,
  });

  final BrowseItem item;
  final String baseUrl;
  final String token;
  final String username;

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  late final ClassicCheckoutService service = ClassicCheckoutService(
    widget.baseUrl,
    widget.token,
  );
  late final ClassicWorkingCopyStore store = ClassicWorkingCopyStore(
    baseUrl: widget.baseUrl,
    username: widget.username,
    nodeId: widget.item.id,
    fileName: widget.item.name,
  );
  CheckoutState? state;
  _PendingCheckin? pending;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    service.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    refresh();
    loadPending();
  }

  Future<Directory> documentFolder() => store.documentFolder();

  Future<File> pendingManifest() async =>
      File(path.join((await documentFolder()).path, 'pending.json'));

  Future<void> loadPending() async {
    try {
      final manifest = await pendingManifest();
      if (!await manifest.exists()) return;
      final saved = _PendingCheckin.fromJson(
        jsonDecode(await manifest.readAsString()) as Map<String, dynamic>,
      );
      if (await File(saved.filePath).exists() && mounted) {
        setState(() => pending = saved);
      }
    } catch (_) {
      // A damaged manifest must not block repository access.
    }
  }

  Future<void> refresh() async {
    try {
      final result = await service.getState(widget.item.id);
      if (mounted) {
        setState(() {
          state = result;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          state = null;
          error = e.toString();
        });
      }
    }
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
      await refresh();
    } catch (e) {
      await refresh();
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<File> workingFile(CheckoutState checkout, {bool download = true}) =>
      store.workingFile(checkout, service, download: download);

  Future<void> openWorkingCopy() async {
    final current = await service.getState(widget.item.id);
    if (!current.checkedOut ||
        current.owner != widget.username ||
        current.workingCopyId == null) {
      throw StateError('You no longer own this checkout.');
    }
    final file = await workingFile(current);
    final result = await OpenFile.open(file.path);
    if (result.type != ResultType.done) throw Exception(result.message);
  }

  Future<void> checkin({required bool useWorkingFile}) async {
    try {
      await _prepareCheckin(useWorkingFile: useWorkingFile);
    } catch (error) {
      if (mounted) setState(() => this.error = error.toString());
    }
  }

  Future<void> _prepareCheckin({required bool useWorkingFile}) async {
    final checkout = await service.getState(widget.item.id);
    if (!checkout.checkedOut ||
        checkout.owner != widget.username ||
        checkout.workingCopyId == null) {
      if (mounted) setState(() => error = 'You no longer own this checkout.');
      return;
    }
    final XFile? selected;
    if (useWorkingFile) {
      final file = await workingFile(checkout, download: false);
      if (!await file.exists()) {
        if (mounted) setState(() => error = 'Open the working file first.');
        return;
      }
      selected = XFile(file.path, name: path.basename(file.path));
    } else {
      selected = await openFile();
    }
    if (selected == null || !mounted) return;
    final comment = TextEditingController();
    bool major = false;
    final result = await showDialog<(String, bool)>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, update) => AlertDialog(
                  title: Text('Check in ${widget.item.name}'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(selected!.name),
                      TextField(
                        controller: comment,
                        onChanged: (_) => update(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Version comment (required)',
                        ),
                      ),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Minor')),
                          ButtonSegment(value: true, label: Text('Major')),
                        ],
                        selected: {major},
                        onSelectionChanged:
                            (values) => update(() => major = values.first),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed:
                          comment.text.trim().isEmpty
                              ? null
                              : () => Navigator.pop(context, (
                                comment.text.trim(),
                                major,
                              )),
                      child: const Text('Check in'),
                    ),
                  ],
                ),
          ),
    );
    comment.dispose();
    if (result == null) return;
    // File pickers can return a provider-backed XFile that disappears later.
    // Keep a stable copy and the user's version choices until Alfresco confirms
    // check-in, including across app restarts and uncertain network responses.
    final folder = await documentFolder();
    final stagingRoot = await Directory(
      path.join(folder.path, 'pending'),
    ).create(recursive: true);
    final staging = await stagingRoot.createTemp();
    final safeName = path
        .basename(selected.name)
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final staged = File(path.join(staging.path, safeName));
    final sink = staged.openWrite();
    await sink.addStream(selected.openRead());
    await sink.close();
    final saved = _PendingCheckin(
      filePath: staged.path,
      comment: result.$1,
      major: result.$2,
      workingCopyId: checkout.workingCopyId!,
      workingCopyCreatedAt: checkout.workingCopyCreatedAt,
    );
    await (await pendingManifest()).writeAsString(
      jsonEncode(saved.toJson()),
      flush: true,
    );
    if (mounted) setState(() => pending = saved);
    await sendPending();
  }

  Future<void> sendPending() async {
    final saved = pending;
    if (saved == null) return;
    await run(() async {
      final current = await service.getState(widget.item.id);
      if (!current.checkedOut ||
          current.owner != widget.username ||
          current.workingCopyId != saved.workingCopyId ||
          current.workingCopyCreatedAt != saved.workingCopyCreatedAt) {
        throw StateError(
          'The original checkout has ended. Review version history before trying again. Your local file is retained.',
        );
      }
      await service.checkin(
        workingCopyId: saved.workingCopyId,
        filePath: saved.filePath,
        fileName: widget.item.name,
        comment: saved.comment,
        major: saved.major,
      );
      await (await pendingManifest()).delete();
      try {
        await File(saved.filePath).delete();
      } catch (_) {
        // The repository check-in succeeded; local cleanup is best effort.
      }
      if (mounted) setState(() => pending = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mine = state?.checkedOut == true && state?.owner == widget.username;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.name),
        actions: [
          IconButton(
            tooltip: 'Refresh checkout status',
            onPressed: busy ? null : refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (busy || (state == null && error == null))
                const LinearProgressIndicator(),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (error != null)
                TextButton(
                  onPressed: busy ? null : refresh,
                  child: const Text('Retry'),
                ),
              if (state != null)
                Text(
                  state!.checkedOut
                      ? 'Checked out by ${state!.owner ?? 'another user'}'
                      : 'Available for checkout',
                ),
              if (state?.versionLabel != null)
                Text('Published version: ${state!.versionLabel}'),
              if (pending != null) ...[
                const SizedBox(height: 12),
                Text(
                  'Local file kept for check-in (${pending!.major ? 'major' : 'minor'}):',
                ),
                SelectableText(pending!.filePath),
                if (mine)
                  TextButton(
                    onPressed: busy ? null : sendPending,
                    child: const Text('Retry pending check-in'),
                  ),
              ],
              const SizedBox(height: 16),
              if (state != null && !state!.checkedOut)
                FilledButton(
                  onPressed:
                      busy
                          ? null
                          : () => run(() => service.checkout(widget.item.id)),
                  child: const Text('Check out'),
                ),
              if (mine && state?.workingCopyId != null) ...[
                FilledButton(
                  onPressed: busy ? null : () => run(openWorkingCopy),
                  child: const Text('Open for editing'),
                ),
                FutureBuilder<File>(
                  future: workingFile(state!, download: false),
                  builder:
                      (context, snapshot) => FutureBuilder<bool>(
                        future:
                            snapshot.hasData
                                ? snapshot.data!.exists()
                                : Future.value(false),
                        builder:
                            (context, exists) =>
                                exists.data == true
                                    ? TextButton(
                                      onPressed:
                                          busy
                                              ? null
                                              : () =>
                                                  checkin(useWorkingFile: true),
                                      child: const Text(
                                        'Check in working file',
                                      ),
                                    )
                                    : const SizedBox.shrink(),
                      ),
                ),
                TextButton(
                  onPressed: busy ? null : () => checkin(useWorkingFile: false),
                  child: const Text('Check in another file'),
                ),
                TextButton(
                  onPressed:
                      busy
                          ? null
                          : () async {
                            final confirmed = await showDialog<bool>(
                              context: context,
                              builder:
                                  (context) => AlertDialog(
                                    title: const Text('Cancel checkout?'),
                                    content: const Text(
                                      'The repository working copy will be discarded.',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed:
                                            () => Navigator.pop(context, false),
                                        child: const Text('Back'),
                                      ),
                                      TextButton(
                                        onPressed:
                                            () => Navigator.pop(context, true),
                                        child: const Text('Cancel checkout'),
                                      ),
                                    ],
                                  ),
                            );
                            if (confirmed == true)
                              await run(() async {
                                final current = await service.getState(
                                  widget.item.id,
                                );
                                if (!current.checkedOut ||
                                    current.owner != widget.username ||
                                    current.workingCopyId == null)
                                  throw StateError(
                                    'You no longer own this checkout.',
                                  );
                                await service.cancel(current.workingCopyId!);
                              });
                          },
                  child: const Text('Cancel checkout'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
