import 'dart:io';

import 'package:eisenvaultappflutter/constants/colors.dart';
import 'package:eisenvaultappflutter/models/browse_item.dart';
import 'package:eisenvaultappflutter/screens/generic_file_preview_screen.dart';
import 'package:eisenvaultappflutter/screens/image_viewer_screen.dart';
import 'package:eisenvaultappflutter/screens/pdf_viewer_screen.dart';
import 'package:eisenvaultappflutter/screens/preview/text_preview_screen.dart';
import 'package:eisenvaultappflutter/screens/preview/svg_preview_screen.dart';
import 'package:eisenvaultappflutter/services/api/angora_base_service.dart';
import 'package:eisenvaultappflutter/services/auth/auth_state_manager.dart';
import 'package:eisenvaultappflutter/services/document/classic_checkout_service.dart';
import 'package:eisenvaultappflutter/services/document/classic_working_copy_store.dart';
import 'package:eisenvaultappflutter/services/document/document_service.dart';
import 'package:eisenvaultappflutter/services/offline/offline_manager.dart';
import 'package:eisenvaultappflutter/utils/file_type_utils.dart';
import 'package:eisenvaultappflutter/utils/logger.dart';
import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Handles file tapping and opening in appropriate viewers
class FileTapHandler {
  final BuildContext context;
  final String instanceType;
  final String baseUrl;
  final String authToken;
  final AngoraBaseService? angoraBaseService;
  final OfflineManager? _offlineManager;
  bool _isLoadingOverlayShown = false;
  bool _isOpening = false;

  FileTapHandler({
    required this.context,
    required this.instanceType,
    required this.baseUrl,
    required this.authToken,
    OfflineManager? offlineManager,
    this.angoraBaseService,
  }) : _offlineManager = offlineManager;

  /// Gets the file type based on file extension
  FileType getFileType(String fileName) {
    return FileTypeUtils.getFileType(fileName);
  }

  /// Handles tapping on a file
  /// Routes to the appropriate viewer based on file type
  Future<void> handleFileTap(BrowseItem document) async {
    if (_isOpening) return;
    _isOpening = true;
    _showLoadingOverlay();
    try {
      final fileType = getFileType(document.name);
      final isOffline =
          await _offlineManager?.isItemOffline(document.id) ?? false;

      // First check if file is available offline
      if (isOffline) {
        final offlineContent = await _offlineManager!.getFileContent(
          document.id,
        );
        if (offlineContent != null) {
          if (!context.mounted) return;
          _hideLoadingOverlay();
          await _openContent(document.name, fileType, offlineContent);
          return;
        }
      }

      if ((instanceType.toLowerCase() == 'classic' ||
              instanceType.toLowerCase() == 'alfresco') &&
          await _openOwnedWorkingCopy(document)) {
        return;
      }

      final documentService = DocumentServiceFactory.getService(
        instanceType,
        baseUrl,
        authToken,
        angoraBaseService: angoraBaseService,
      );

      final fileContent = await documentService.getDocumentContent(document);

      if (!context.mounted) return;

      _hideLoadingOverlay();
      await _openContent(document.name, fileType, fileContent);
    } catch (e) {
      EVLogger.error('Error handling file tap', e);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error loading file: ${e.toString()}'),
            backgroundColor: EVColors.errorRed,
          ),
        );
      }
    } finally {
      _hideLoadingOverlay();
      _isOpening = false;
    }
  }

  Future<void> previewContent(
    String fileName,
    Future<dynamic> Function() load,
  ) async {
    if (_isOpening) return;
    _isOpening = true;
    _showLoadingOverlay();
    try {
      final content = await load();
      if (!context.mounted) return;
      _hideLoadingOverlay();
      _openAppropriateViewer(fileName, getFileType(fileName), content);
    } catch (error) {
      EVLogger.error('Could not open document preview', error);
      if (context.mounted) {
        _hideLoadingOverlay();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t open this preview. Please try again.'),
          ),
        );
      }
    } finally {
      _hideLoadingOverlay();
      _isOpening = false;
    }
  }

  Future<bool> _openOwnedWorkingCopy(BrowseItem document) async {
    final auth = AuthStateManager();
    final username = auth.username;
    if (username == null ||
        username.isEmpty ||
        auth.currentToken != authToken ||
        auth.baseUrl != baseUrl) {
      return false;
    }
    final service = ClassicCheckoutService(baseUrl, authToken);
    try {
      final checkout = await service.getState(document.id);
      if (!checkout.checkedOut ||
          checkout.owner != username ||
          checkout.workingCopyId == null) {
        return false;
      }
      final file = await ClassicWorkingCopyStore(
        baseUrl: baseUrl,
        username: username,
        nodeId: document.id,
        fileName: document.name,
      ).workingFile(checkout, service);
      if (!context.mounted) return true;
      _hideLoadingOverlay();
      final result = await OpenFile.open(file.path);
      if (result.type == ResultType.done) return true;
    } catch (error) {
      // A signing checkout or unknown repository state must not grant editing.
      EVLogger.debug('Opening published viewing copy', {
        'reason': error.runtimeType.toString(),
      });
    } finally {
      service.dispose();
    }
    return false;
  }

  Future<void> _openContent(
    String fileName,
    FileType fileType,
    dynamic fileContent,
  ) async {
    if (instanceType.toLowerCase() == 'classic' ||
        instanceType.toLowerCase() == 'alfresco') {
      bool opened = false;
      try {
        opened = await _openClassicViewingCopy(fileName, fileContent);
      } catch (error) {
        EVLogger.error('Could not open external viewer', error);
      }
      if (opened) return;
    }
    if (context.mounted) {
      _openAppropriateViewer(fileName, fileType, fileContent);
    }
  }

  Future<bool> _openClassicViewingCopy(
    String fileName,
    dynamic fileContent,
  ) async {
    final temporary = await getTemporaryDirectory();
    final folder =
        await Directory(
          path.join(temporary.path, 'eisenvault_view'),
        ).createTemp();
    final safeName = path
        .basename(fileName)
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = File(path.join(folder.path, safeName));
    await file.writeAsBytes(fileContent as List<int>, flush: true);

    // The file attribute guides Office and AutoCAD into their read-only paths.
    // The app never offers to upload a viewing copy to the repository.
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      bool markedReadOnly = false;
      try {
        final result =
            Platform.isWindows
                ? await Process.run('attrib.exe', ['+R', file.path])
                : await Process.run('chmod', ['444', file.path]);
        markedReadOnly = result.exitCode == 0;
      } catch (error) {
        EVLogger.error('Could not mark viewing copy read-only', error);
      }
      if (!markedReadOnly && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not mark the local copy read-only. Checkout is still required to publish changes.',
            ),
          ),
        );
      }
    }

    final result = await OpenFile.open(file.path);
    if (result.type == ResultType.done) return true;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No external app opened $fileName. Showing preview.'),
        ),
      );
    }
    return false;
  }

  void _showLoadingOverlay() {
    if (!context.mounted || _isLoadingOverlayShown) return;
    _isLoadingOverlayShown = true;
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
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      SizedBox(width: 16),
                      Text('Loading file...'),
                    ],
                  ),
                ),
              ),
            ),
          ),
    ).whenComplete(() => _isLoadingOverlayShown = false);
  }

  void _hideLoadingOverlay() {
    if (!context.mounted || !_isLoadingOverlayShown) return;
    _isLoadingOverlayShown = false;
    Navigator.of(context, rootNavigator: true).pop();
  }

  /// Opens the appropriate viewer based on file type
  void _openAppropriateViewer(
    String fileName,
    FileType fileType,
    dynamic fileContent,
  ) {
    switch (fileType) {
      case FileType.pdf:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder:
                (context) =>
                    PdfViewerScreen(title: fileName, pdfContent: fileContent),
          ),
        );
        break;
      case FileType.image:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder:
                (context) => ImageViewerScreen(
                  title: fileName,
                  imageContent: fileContent,
                ),
          ),
        );
        break;
      case FileType.text:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder:
                (context) => TextPreviewScreen(
                  title: fileName,
                  fileContent: fileContent,
                  mimeType: _getMimeTypeFromFileType(fileName, fileType),
                ),
          ),
        );
        break;

      case FileType.vector:
        if (fileName.toLowerCase().endsWith('.svg')) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder:
                  (context) => SvgPreviewScreen(
                    title: fileName,
                    fileContent: fileContent,
                    mimeType: _getMimeTypeFromFileType(fileName, fileType),
                  ),
            ),
          );
        } else {
          _openGenericPreview(fileName, fileType, fileContent);
        }
        break;
      case FileType.spreadsheet:
      case FileType.officeDocument:
      case FileType.openDocument:
      case FileType.cad:
      case FileType.video:
      case FileType.audio:
      case FileType.other:
      case FileType.unknown:
        {
          EVLogger.debug(
            'Opening generic preview for file: $fileName of type $fileType',
          );
          _openGenericPreview(fileName, fileType, fileContent);
        }

        break;
    }
  }

  void _openGenericPreview(
    String fileName,
    FileType fileType,
    dynamic fileContent,
  ) {
    String mimeType = _getMimeTypeFromFileType(fileName, fileType);
    EVLogger.debug(
      'Opening generic preview for file: $fileName of type $fileType with mime type $mimeType',
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder:
            (context) => GenericFilePreviewScreen(
              title: fileName,
              fileContent: fileContent,
              mimeType: mimeType,
            ),
      ),
    );
  }

  /// Helper method to convert FileType to MIME type
  String _getMimeTypeFromFileType(String fileName, FileType fileType) {
    final extension = fileName.toLowerCase().split('.').last;

    switch (fileType) {
      case FileType.officeDocument:
        switch (extension) {
          case 'doc':
            return 'application/msword';
          case 'docx':
            return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
          case 'xls':
            return 'application/vnd.ms-excel';
          case 'xlsx':
            return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
          case 'ppt':
            return 'application/vnd.ms-powerpoint';
          case 'pptx':
            return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
          default:
            return 'application/octet-stream';
        }
      case FileType.openDocument:
        switch (extension) {
          case 'odt':
            return 'application/vnd.oasis.opendocument.text';
          case 'ods':
            return 'application/vnd.oasis.opendocument.spreadsheet';
          case 'odp':
            return 'application/vnd.oasis.opendocument.presentation';
          default:
            return 'application/octet-stream';
        }
      case FileType.spreadsheet:
        switch (extension) {
          case 'csv':
            return 'text/csv';
          case 'tsv':
            return 'text/tab-separated-values';
          case 'xls':
            return 'application/vnd.ms-excel';
          case 'xlsx':
            return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
          default:
            return 'application/octet-stream';
        }
      case FileType.text:
        switch (extension) {
          case 'txt':
            return 'text/plain';
          case 'md':
            return 'text/markdown';
          case 'html':
          case 'htm':
            return 'text/html';
          case 'json':
            return 'application/json';
          case 'xml':
            return 'application/xml';
          default:
            return 'text/plain';
        }
      case FileType.vector:
        switch (extension) {
          case 'svg':
            return 'image/svg+xml';
          case 'ai':
            return 'application/postscript';
          default:
            return 'application/octet-stream';
        }
      case FileType.cad:
        switch (extension) {
          case 'dwg':
            return 'application/acad';
          case 'dxf':
            return 'application/dxf';
          default:
            return 'application/octet-stream';
        }
      case FileType.video:
        switch (extension) {
          case 'mp4':
            return 'video/mp4';
          case 'mov':
            return 'video/quicktime';
          case 'avi':
            return 'video/x-msvideo';
          case 'wmv':
            return 'video/x-ms-wmv';
          case 'flv':
            return 'video/x-flv';
          case 'mkv':
            return 'video/x-matroska';
          default:
            return 'video/octet-stream';
        }
      case FileType.audio:
        switch (extension) {
          case 'mp3':
            return 'audio/mpeg';
          case 'wav':
            return 'audio/wav';
          case 'ogg':
            return 'audio/ogg';
          case 'm4a':
            return 'audio/mp4';
          case 'flac':
            return 'audio/flac';
          default:
            return 'audio/octet-stream';
        }
      default:
        return 'application/octet-stream';
    }
  }
}
