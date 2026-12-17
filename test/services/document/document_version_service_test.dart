import 'dart:convert';

import 'package:eisenvaultappflutter/services/document/document_version_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

DocumentVersionService _service(String repository) => DocumentVersionService(
  baseUrl: 'https://repository.example',
  authToken: 'fixture-token',
  instanceType: repository,
  customerHostname: 'tenant.example',
);

void main() {
  test(
    'Angora loads history and downloads without forwarding repository headers',
    () async {
      await http.runWithClient(
        () async {
          final service = _service('Angora');
          final result = await service.list('doc', page: 2);
          final version = result.versions.single;
          expect(version.id, 'stored-id');
          expect(version.label, '3');
          expect(version.isCurrent, isTrue);
          expect(version.author, 'Alex');
          expect(result.hasMore, isFalse);
          expect(await service.download('doc', version.id), [1, 2, 3]);
        },
        () => MockClient((request) async {
          expect(request.method, 'GET');
          if (request.url.host == 'storage.example') {
            expect(request.headers['authorization'], isNull);
            expect(request.headers['x-customer-hostname'], isNull);
            return http.Response.bytes([1, 2, 3], 200);
          }
          expect(request.headers['authorization'], 'fixture-token');
          expect(request.headers['x-customer-hostname'], 'tenant.example');
          if (request.url.path.endsWith('/download')) {
            expect(
              request.url.path,
              '/api/files/doc/versions/stored-id/download',
            );
            return http.Response(
              '{"data":{"download_link":"https://storage.example/object"}}',
              200,
            );
          }
          expect(request.url.path, '/api/files/doc/versions');
          expect(request.url.queryParameters, {'page': '2', 'limit': '20'});
          return http.Response(
            jsonEncode({
              'meta': {'has_more': false},
              'data': [
                {
                  '_id': 'stored-id',
                  'versionNumber': 3,
                  'rawFileName': 'report.pdf',
                  'isCurrent': true,
                  'createdBy': {'displayName': 'Alex'},
                },
              ],
            }),
            200,
          );
        }),
      );
    },
  );

  test(
    'Alfresco uses pagination metadata and version content endpoint',
    () async {
      await http.runWithClient(
        () async {
          final service = _service('Classic');
          final result = await service.list('doc', page: 1);
          expect(result.hasMore, isTrue);
          expect(result.versions.single.label, '2.0');
          expect(result.versions.single.isCurrent, isTrue);
          expect(result.versions.single.comment, 'Reviewed');
          expect(await service.download('doc', '2.0'), [4, 5]);
        },
        () => MockClient((request) async {
          expect(request.headers['authorization'], 'Basic fixture-token');
          if (request.url.path.endsWith('/content')) {
            expect(
              request.url.path,
              endsWith('/nodes/doc/versions/2.0/content'),
            );
            return http.Response.bytes([4, 5], 200);
          }
          expect(request.url.path, endsWith('/nodes/doc/versions'));
          expect(request.url.queryParameters, {
            'skipCount': '0',
            'maxItems': '20',
          });
          return http.Response(
            jsonEncode({
              'list': {
                'pagination': {'hasMoreItems': true},
                'entries': [
                  {
                    'entry': {
                      'id': '2.0',
                      'name': 'report.pdf',
                      'versionComment': 'Reviewed',
                    },
                  },
                ],
              },
            }),
            200,
          );
        }),
      );
    },
  );
}
