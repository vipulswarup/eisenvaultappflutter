import 'dart:convert';
import 'dart:io';

import 'package:eisenvaultappflutter/services/upload/angora/angora_upload_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  for (final fail in [false, true]) {
    test(
      'Angora ${fail ? "aborts a rejected part" : "completes S3 parts"}',
      () async {
        const partSize = 8 * 1024 * 1024;
        final directory = await Directory.systemTemp.createTemp();
        addTearDown(() => directory.delete(recursive: true));
        final file = File('${directory.path}/file.pdf');
        final handle = await file.open(mode: FileMode.write);
        await handle.truncate(partSize + 3);
        await handle.close();

        final calls = <String>[];
        final sentLengths = <int>[];
        final apiHeaders = <String>[];
        final future = http.runWithClient(
          () {
            return AngoraUploadService(
              baseUrl: 'https://docs.example',
              authToken: 'repository-token',
            ).uploadDocument(
              parentFolderId: 'folder',
              filePath: file.path,
              fileName: 'résumé.pdf',
            );
          },
          () => MockClient((request) async {
            calls.add(request.url.path);
            if (request.url.host == 'storage.example') {
              expect(request.method, 'PUT');
              expect(request.headers, isNot(contains('authorization')));
              expect(request.headers, isNot(contains('x-customer-hostname')));
              sentLengths.add(request.bodyBytes.length);
              return http.Response(
                '',
                fail ? 403 : 200,
                headers: {'etag': '"part-${sentLengths.length}"'},
              );
            }
            expect(request.headers['authorization'], 'repository-token');
            expect(request.headers['x-customer-hostname'], 'docs.example');
            apiHeaders.add(request.headers['x-file-id']!);
            expect(
              request.headers['x-file-name'],
              Uri.encodeComponent('résumé.pdf'),
            );
            switch (request.url.path.split('/').last) {
              case 'init':
                return http.Response(
                  '{"data":{"upload_id":"session","key":"object"}}',
                  200,
                );
              case 'presign-batch':
                final body = jsonDecode(request.body) as Map;
                expect(body['uploadId'], 'session');
                final number = (body['partNumbers'] as List).single;
                return http.Response(
                  jsonEncode({
                    'data': {
                      'urls': {'$number': 'https://storage.example/$number'},
                    },
                  }),
                  200,
                );
              case 'complete':
                expect((jsonDecode(request.body) as Map)['parts'], [
                  {'PartNumber': 1, 'ETag': '"part-1"'},
                  {'PartNumber': 2, 'ETag': '"part-2"'},
                ]);
                return http.Response('{"data":{"node_id":"created"}}', 201);
              case 'abort':
                return http.Response('{"data":{"aborted":true}}', 200);
              default:
                throw StateError('Unexpected path: ${request.url.path}');
            }
          }),
        );

        if (fail) {
          await expectLater(future, throwsStateError);
          expect(sentLengths, [partSize]);
          expect(calls.last, '/api/uploads/abort');
          expect(calls, isNot(contains('/api/uploads/multipart/complete')));
        } else {
          expect((await future)['data'], {'node_id': 'created'});
          expect(sentLengths, [partSize, 3]);
          expect(calls.last, '/api/uploads/multipart/complete');
        }
        expect(apiHeaders.toSet(), hasLength(1));
      },
    );
  }
  for (final confirmed in [true, false]) {
    test(
      'Angora reports whether the target version upload was confirmed ($confirmed)',
      () async {
        final directory = await Directory.systemTemp.createTemp();
        addTearDown(() => directory.delete(recursive: true));
        final fixture = await File(
          '${directory.path}/renamed.txt',
        ).writeAsString('new version');
        final requests = <String>[];
        final future = http.runWithClient(
          () => AngoraUploadService(
            baseUrl: 'https://docs.example',
            authToken: 'repository-token',
          ).uploadNewVersion(
            parentFolderId: 'folder',
            documentId: 'existing',
            documentName: 'original.txt',
            filePath: fixture.path,
            comment: 'Revision note',
          ),
          () => MockClient((request) async {
            final operation = request.url.path.split('/').last;
            requests.add(operation);
            if (request.method == 'PUT') {
              expect(request.headers['x-upload-new-version'], isNull);
              expect(request.headers['x-target-node-id'], isNull);
              expect(request.body, 'new version');
              return http.Response('', 200, headers: {'etag': '"etag"'});
            }
            expect(request.headers['x-upload-new-version'], 'true');
            expect(request.headers['x-target-node-id'], 'existing');
            expect(request.headers['x-file-name'], 'original.txt');
            switch (operation) {
              case 'init':
                return http.Response(
                  '{"data":{"upload_id":"session","key":"object"}}',
                  200,
                );
              case 'presign-batch':
                return http.Response(
                  '{"data":{"urls":{"1":"https://storage.example/part"}}}',
                  200,
                );
              case 'complete':
                expect(
                  (jsonDecode(request.body) as Map)['comment'],
                  'Revision note',
                );
                return http.Response(
                  confirmed
                      ? '{"data":{"node_id":"existing"}}'
                      : '{"data":{"node_id":"different"}}',
                  201,
                );
              default:
                throw StateError('Unexpected request to $operation');
            }
          }),
        );
        if (confirmed) {
          await future;
        } else {
          await expectLater(
            future,
            throwsA(isA<AngoraVersionUploadUnconfirmed>()),
          );
        }
        expect(requests, ['init', 'presign-batch', 'part', 'complete']);
      },
    );
  }
}
