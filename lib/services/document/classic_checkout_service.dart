import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../api/classic_base_service.dart';

class CheckoutState {
  const CheckoutState({
    required this.checkedOut,
    this.owner,
    this.workingCopyId,
    this.workingCopyCreatedAt,
    this.versionLabel,
  });

  final bool checkedOut;
  final String? owner;
  final String? workingCopyId;
  final String? workingCopyCreatedAt;
  final String? versionLabel;
}

class ClassicCheckoutService {
  ClassicCheckoutService(String baseUrl, String token, {http.Client? client})
    : _base = ClassicBaseService(baseUrl),
      _client = client ?? http.Client() {
    _base.setToken(token);
  }

  final ClassicBaseService _base;
  final http.Client _client;

  void dispose() => _client.close();

  Uri _uri(String nodeId, [Map<String, String>? parameters]) {
    final root = Uri.parse(
      _base.buildUrl('api/-default-/public/cmis/versions/1.1/browser/root'),
    );
    return root.replace(queryParameters: {'objectId': nodeId, ...?parameters});
  }

  Map<String, String> get _headers => {
    'Authorization': _base.createHeaders()['Authorization'] ?? '',
    'Accept': 'application/json',
  };

  dynamic _response(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'Repository request failed (${response.statusCode}).';
      try {
        final body = jsonDecode(response.body);
        if (body is Map && body['message'] is String) message = body['message'];
      } catch (_) {}
      throw HttpException(message);
    }
    if (response.body.isEmpty) return null;
    return jsonDecode(response.body);
  }

  Future<CheckoutState> getState(String nodeId) async {
    final nodeUri = Uri.parse(
      _base.buildUrl('api/-default-/public/alfresco/versions/1/nodes/$nodeId'),
    );
    final node = _response(await _client.get(nodeUri, headers: _headers));
    final aspects = (node['entry']['aspectNames'] as List?) ?? [];
    if (aspects.contains('evsign:signingInProgress')) {
      throw StateError('A signing session is in progress for this document.');
    }
    final response = await _client.get(
      _uri(nodeId, {'cmisselector': 'object'}),
      headers: _headers,
    );
    final properties = _response(response)['properties'] as Map;
    dynamic value(String name) => (properties[name] as Map?)?['value'];
    final checkedOut = value('cmis:isVersionSeriesCheckedOut') == true;
    final workingCopyId = value('cmis:versionSeriesCheckedOutId') as String?;
    String? workingCopyCreatedAt;
    if (checkedOut && workingCopyId != null) {
      final workingCopyResponse = await _client.get(
        _uri(workingCopyId, {'cmisselector': 'object'}),
        headers: _headers,
      );
      if (workingCopyResponse.statusCode == 200) {
        final workingCopy = _response(workingCopyResponse);
        workingCopyCreatedAt =
            (workingCopy['properties']?['cmis:creationDate']?['value'])
                ?.toString();
      }
    }
    return CheckoutState(
      checkedOut: checkedOut,
      owner: value('cmis:versionSeriesCheckedOutBy') as String?,
      workingCopyId: workingCopyId,
      workingCopyCreatedAt: workingCopyCreatedAt,
      versionLabel: value('cmis:versionLabel')?.toString(),
    );
  }

  Future<void> checkout(String nodeId) async {
    _response(
      await _client.post(
        _uri(nodeId),
        headers: _headers,
        body: {'cmisaction': 'checkOut'},
      ),
    );
  }

  Future<void> downloadWorkingCopyToFile(
    String workingCopyId,
    File destination,
  ) async {
    final request = http.Request(
      'GET',
      _uri(workingCopyId, {'cmisselector': 'content'}),
    )..headers.addAll(_headers);
    final response = await _client.send(request);
    if (response.statusCode != 200) {
      throw HttpException(
        'Could not download the working copy (${response.statusCode}).',
      );
    }
    final sink = destination.openWrite();
    try {
      await sink.addStream(response.stream);
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  Future<void> cancel(String workingCopyId) async {
    _response(
      await _client.post(
        _uri(workingCopyId),
        headers: _headers,
        body: {'cmisaction': 'cancelCheckOut'},
      ),
    );
  }

  Future<void> checkin({
    required String workingCopyId,
    required String filePath,
    required String fileName,
    required String comment,
    required bool major,
  }) async {
    if (comment.trim().isEmpty) {
      throw ArgumentError('A version comment is required.');
    }
    final request =
        http.MultipartRequest('POST', _uri(workingCopyId))
          ..headers.addAll(_headers)
          ..fields.addAll({
            'cmisaction': 'checkIn',
            'major': major.toString(),
            'checkinComment': comment,
          })
          ..files.add(
            await http.MultipartFile.fromPath(
              'content',
              filePath,
              filename: fileName,
            ),
          );
    _response(await http.Response.fromStream(await _client.send(request)));
  }
}
