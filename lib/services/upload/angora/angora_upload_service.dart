import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:eisenvaultappflutter/models/upload/batch_upload_models.dart';
import 'package:eisenvaultappflutter/services/api/angora_base_service.dart';
import 'package:eisenvaultappflutter/services/upload/base/upload_service.dart';

class AngoraUploadService extends BaseUploadService {
  final AngoraBaseService _baseService;
  final String _customerHostname;
  static const _apiTimeout = Duration(seconds: 30);
  static const _partTimeout = Duration(minutes: 5);

  AngoraUploadService({
    required String baseUrl,
    required String authToken,
    String? customerHostname,
    super.onProgressUpdate,
  }) : _baseService = AngoraBaseService(baseUrl),
       _customerHostname =
           customerHostname?.isNotEmpty == true
               ? customerHostname!
               : Uri.parse(baseUrl).host {
    _baseService.setToken(authToken);
  }

  @override
  bool get supportsChunkedUpload => true;

  @override
  bool get supportsResumableUpload => false;

  @override
  int get maxUploadSizeBytes => 5 * 1024 * 1024 * 1024 * 1024;

  @override
  Future<Map<String, dynamic>> uploadDocument({
    required String parentFolderId,
    String? filePath,
    Uint8List? fileBytes,
    required String fileName,
    String? description,
    Function(UploadProgress)? onProgressUpdate,
  }) => _upload(
    parentFolderId: parentFolderId,
    fileName: fileName,
    filePath: filePath,
    fileBytes: fileBytes,
    description: description,
    onProgressUpdate: onProgressUpdate,
  );

  Future<void> uploadNewVersion({
    required String parentFolderId,
    required String documentId,
    required String documentName,
    required String filePath,
    String? comment,
    Function(UploadProgress)? onProgressUpdate,
  }) async {
    if (parentFolderId.isEmpty || documentId.isEmpty) {
      throw ArgumentError('The document and its parent folder are required');
    }
    await _upload(
      parentFolderId: parentFolderId,
      fileName: documentName,
      filePath: filePath,
      targetDocumentId: documentId,
      description: comment,
      onProgressUpdate: onProgressUpdate,
    );
  }

  Future<Map<String, dynamic>> _upload({
    required String parentFolderId,
    required String fileName,
    String? filePath,
    Uint8List? fileBytes,
    String? targetDocumentId,
    String? description,
    Function(UploadProgress)? onProgressUpdate,
  }) async {
    validateUploadInputs(filePath: filePath, fileBytes: fileBytes);
    final file = filePath == null ? null : File(filePath);
    final length = file == null ? fileBytes!.length : await file.length();
    if (length == 0 || length > maxUploadSizeBytes) {
      throw ArgumentError('File size is outside the Angora upload limits');
    }

    final random = Random.secure();
    final idBytes = List.generate(16, (_) => random.nextInt(256));
    idBytes[6] = (idBytes[6] & 15) | 64;
    idBytes[8] = (idBytes[8] & 63) | 128;
    final hex =
        idBytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final fileId =
        '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    final callback = onProgressUpdate ?? this.onProgressUpdate;
    void report(int bytes, String status) => callback?.call(
      UploadProgress(
        fileId: fileId,
        uploadedBytes: bytes,
        totalBytes: length,
        status: status,
      ),
    );

    final headers =
        _baseService.createHeaders(serviceName: 'service-file')
          ..['x-customer-hostname'] = _customerHostname
          ..['x-file-id'] = fileId
          ..['x-parent-id'] = parentFolderId
          ..['x-file-name'] = Uri.encodeComponent(fileName)
          ..['x-file-size'] = '$length'
          ..['x-start-byte'] = '0';
    if (targetDocumentId != null) {
      headers['x-upload-new-version'] = 'true';
      headers['x-target-node-id'] = Uri.encodeComponent(targetDocumentId);
    }

    final client = http.Client();
    Future<Map<String, dynamic>> post(
      String path,
      Map<String, dynamic> body,
    ) async {
      final response = await client
          .post(
            Uri.parse(_baseService.buildUrl('uploads/$path')),
            headers: headers,
            body: jsonEncode(body),
          )
          .timeout(_apiTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(
          'Angora upload $path failed (HTTP ${response.statusCode})',
        );
      }
      return jsonDecode(response.body) as Map<String, dynamic>;
    }

    var initializing = false;
    var completing = false;
    try {
      report(0, UploadStatus.waiting);
      initializing = true;
      final init = (await post('multipart/init', {}))['data'] as Map;
      final uploadId = init['upload_id'] as String;
      final key = init['key'] as String;
      final session = {'uploadId': uploadId, 'key': key};
      final partSize = max(8 * 1024 * 1024, (length + 9999) ~/ 10000);
      final parts = <Map<String, dynamic>>[];
      report(0, UploadStatus.inProgress);
      for (var start = 0; start < length; start += partSize) {
        final end = min(start + partSize, length);
        final number = parts.length + 1;
        final signed =
            (await post('multipart/presign-batch', {
                  ...session,
                  'partNumbers': [number],
                }))['data']
                as Map;
        final url = Uri.parse((signed['urls'] as Map)['$number'] as String);
        if (url.scheme != 'https' || url.host.isEmpty) {
          throw StateError('Angora returned an invalid S3 upload URL');
        }
        final source =
            file?.openRead(start, end) ??
            Stream.value(Uint8List.sublistView(fileBytes!, start, end));
        var sent = start;
        final request = _S3PartRequest(
          url,
          end - start,
          source.map((chunk) {
            sent += chunk.length;
            report(sent, UploadStatus.inProgress);
            return chunk;
          }),
        );
        final storage = http.Client();
        try {
          final response = await storage.send(request).timeout(_partTimeout);
          await response.stream.drain<void>().timeout(_partTimeout);
          final etag = response.headers['etag'];
          if (response.statusCode < 200 ||
              response.statusCode >= 300 ||
              etag == null ||
              etag.isEmpty) {
            throw StateError(
              'S3 upload part $number failed (HTTP ${response.statusCode})',
            );
          }
          parts.add({'PartNumber': number, 'ETag': etag});
        } on http.ClientException {
          // ClientException can include the presigned URL.
          throw StateError('Connection failed during S3 upload part $number');
        } finally {
          storage.close();
        }
      }
      completing = true;
      final result = await post('multipart/complete', {
        ...session,
        'parts': parts,
        if (description?.isNotEmpty == true) 'comment': description,
      });
      if (targetDocumentId != null) {
        final data = result['data'] as Map;
        if ((data['node_id'] ?? data['nodeId']) != targetDocumentId) {
          throw StateError('Angora did not confirm the target document');
        }
      }
      report(length, UploadStatus.success);
      return result;
    } catch (_) {
      if (initializing && !completing) {
        try {
          await post('abort', {});
        } catch (_) {
          // Keep the original upload failure.
        }
      }
      report(0, UploadStatus.failed);
      if (targetDocumentId != null && completing) {
        throw const AngoraVersionUploadUnconfirmed();
      }
      rethrow;
    } finally {
      client.close();
    }
  }
}

/// Completion may have succeeded even when its response was lost.
class AngoraVersionUploadUnconfirmed implements Exception {
  const AngoraVersionUploadUnconfirmed();
}

class _S3PartRequest extends http.BaseRequest {
  final Stream<List<int>> _source;

  _S3PartRequest(Uri url, int length, this._source) : super('PUT', url) {
    contentLength = length;
    followRedirects = false;
  }

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_source);
  }
}
