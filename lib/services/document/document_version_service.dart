import 'dart:convert';
import 'dart:typed_data';

import 'package:eisenvaultappflutter/services/api/angora_base_service.dart';
import 'package:eisenvaultappflutter/services/api/classic_base_service.dart';
import 'package:eisenvaultappflutter/utils/http_utils.dart';
import 'package:http/http.dart' as http;

class DocumentVersion {
  const DocumentVersion({
    required this.id,
    required this.label,
    required this.name,
    required this.isCurrent,
    this.date,
    this.author,
    this.comment,
  });

  final String id;
  final String label;
  final String? name;
  final bool isCurrent;
  final String? date;
  final String? author;
  final String? comment;
}

class DocumentVersionService {
  DocumentVersionService({
    required String baseUrl,
    required String authToken,
    required String instanceType,
    required String customerHostname,
  }) : _angora = instanceType.toLowerCase() == 'angora',
       _angoraService = AngoraBaseService(baseUrl)..setToken(authToken),
       _classicService = ClassicBaseService(baseUrl)..setToken(
         authToken.startsWith('Basic ') || authToken.startsWith('Bearer ')
             ? authToken
             : 'Basic $authToken',
       ),
       _tenant =
           customerHostname.isEmpty
               ? Uri.parse(baseUrl).host
               : customerHostname;

  static const pageSize = 20;
  final bool _angora;
  final AngoraBaseService _angoraService;
  final ClassicBaseService _classicService;
  final String _tenant;

  Uri _versionsUri(String documentId) {
    final id = Uri.encodeComponent(documentId);
    return Uri.parse(
      _angora
          ? _angoraService.buildUrl('files/$id/versions')
          : _classicService.buildUrl(
            'api/-default-/public/alfresco/versions/1/nodes/$id/versions',
          ),
    );
  }

  Map<String, String> get _headers =>
      _angora
          ? {
            ..._angoraService.createHeaders(serviceName: 'service-file'),
            'x-customer-hostname': _tenant,
          }
          : _classicService.createHeaders();

  Future<({List<DocumentVersion> versions, bool hasMore})> list(
    String documentId, {
    required int page,
  }) async {
    final uri = _versionsUri(documentId).replace(
      queryParameters:
          _angora
              ? {'page': '$page', 'limit': '$pageSize'}
              : {
                'skipCount': '${(page - 1) * pageSize}',
                'maxItems': '$pageSize',
              },
    );
    final response = await http
        .get(uri, headers: _headers)
        .timeout(apiRequestTimeout);
    if (response.statusCode != 200) {
      throw StateError(
        'Version history request failed (${response.statusCode})',
      );
    }

    final responseJson = jsonDecode(response.body) as Map<String, dynamic>;
    final items =
        (_angora ? responseJson['data'] : responseJson['list']['entries'])
            as List;
    final versions = <DocumentVersion>[];
    for (var index = 0; index < items.length; index++) {
      final item = (_angora ? items[index] : items[index]['entry']) as Map;
      final id = (item['id'] ?? item['_id']) as String?;
      if (id == null || id.isEmpty) {
        throw const FormatException('Version is missing its identifier');
      }
      final author =
          _angora
              ? item['created_by'] ?? item['createdBy']
              : item['modifiedByUser'];
      versions.add(
        DocumentVersion(
          id: id,
          label:
              _angora
                  ? (item['version_number'] ?? item['versionNumber'] ?? id)
                      .toString()
                  : id,
          name:
              (_angora
                      ? item['raw_file_name'] ?? item['rawFileName']
                      : item['name'])
                  as String?,
          isCurrent:
              _angora
                  ? (item['is_current'] ?? item['isCurrent']) == true
                  : page == 1 && index == 0,
          date:
              (_angora
                      ? item['created_at'] ?? item['createdAt']
                      : item['modifiedAt'])
                  as String?,
          author:
              author is Map
                  ? (author['displayName'] ??
                          author['display_name'] ??
                          author['fullName'] ??
                          author['full_name'] ??
                          author['name'])
                      ?.toString()
                  : null,
          comment:
              (_angora ? item['comment'] : item['versionComment']) as String?,
        ),
      );
    }

    final meta =
        _angora ? responseJson['meta'] : responseJson['list']['pagination'];
    final hasMore =
        meta is Map
            ? (meta['has_more'] ?? meta['hasMore'] ?? meta['hasMoreItems'])
            : null;
    final totalPages =
        meta is Map ? meta['total_pages'] ?? meta['totalPages'] : null;
    return (
      versions: versions,
      hasMore:
          hasMore is bool
              ? hasMore
              : totalPages is num
              ? page < totalPages
              : versions.length == pageSize,
    );
  }

  Future<Uint8List> download(String documentId, String versionId) async {
    final versions = _versionsUri(documentId);
    final version = Uri.encodeComponent(versionId);
    if (!_angora) {
      final response = await http
          .get(
            Uri.parse('$versions/$version/content'),
            headers: {..._headers, 'Accept': 'application/octet-stream, */*'},
          )
          .timeout(downloadRequestTimeout);
      if (response.statusCode != 200) {
        throw StateError('Version download failed (${response.statusCode})');
      }
      return response.bodyBytes;
    }
    final info = await http
        .get(Uri.parse('$versions/$version/download'), headers: _headers)
        .timeout(apiRequestTimeout);
    if (info.statusCode != 200) {
      throw StateError('Version download link failed (${info.statusCode})');
    }
    final data = (jsonDecode(info.body) as Map)['data'] as Map;
    final link = Uri.tryParse(
      (data['download_link'] ?? data['downloadLink']) as String,
    );
    if (link == null || link.scheme != 'https' || link.host.isEmpty) {
      throw StateError('Invalid version download link');
    }
    try {
      final response = await http.get(link).timeout(downloadRequestTimeout);
      if (response.statusCode == 200) return response.bodyBytes;
    } catch (_) {
      // Storage requests can include the presigned URL in transport errors.
    }
    throw StateError('Couldn’t download the selected version');
  }
}
