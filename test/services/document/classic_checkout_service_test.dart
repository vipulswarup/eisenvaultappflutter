import 'dart:convert';
import 'dart:io';

import 'package:eisenvaultappflutter/services/document/classic_checkout_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const baseUrl = 'https://classic.example/alfresco';
  const token = 'Basic ticket';
  const nodeId = 'node-1';
  const workingCopyId = 'node-1;pwc';

  test('reads checkout owner and working-copy identity', () async {
    final requests = <Uri>[];
    final service = ClassicCheckoutService(
      baseUrl,
      token,
      client: MockClient((request) async {
        requests.add(request.url);
        expect(request.headers['authorization'], token);
        if (request.url.path.endsWith('/nodes/$nodeId')) {
          return http.Response(
            jsonEncode({
              'entry': {'aspectNames': []},
            }),
            200,
          );
        }
        if (request.url.queryParameters['objectId'] == nodeId) {
          return http.Response(
            jsonEncode({
              'properties': {
                'cmis:isVersionSeriesCheckedOut': {'value': true},
                'cmis:versionSeriesCheckedOutBy': {'value': 'alice'},
                'cmis:versionSeriesCheckedOutId': {'value': workingCopyId},
                'cmis:versionLabel': {'value': '1.0'},
              },
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'properties': {
              'cmis:creationDate': {'value': '2026-11-24T10:00:00Z'},
            },
          }),
          200,
        );
      }),
    );

    final state = await service.getState(nodeId);
    expect(state.checkedOut, isTrue);
    expect(state.owner, 'alice');
    expect(state.workingCopyId, workingCopyId);
    expect(state.workingCopyCreatedAt, '2026-11-24T10:00:00Z');
    expect(state.versionLabel, '1.0');
    expect(requests[1].path, endsWith('/browser/root'));
    expect(requests[2].queryParameters['objectId'], workingCopyId);
    service.dispose();
  });

  test(
    'sends CMIS checkout, check-in and cancel with version comment',
    () async {
      final requests = <http.Request>[];
      final service = ClassicCheckoutService(
        baseUrl,
        token,
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            '{}',
            request.body.contains('checkIn') ? 201 : 200,
          );
        }),
      );
      final directory = await Directory.systemTemp.createTemp('checkout_test_');
      final file = File('${directory.path}/edited.docx');
      await file.writeAsString('edited document');
      try {
        await service.checkout(nodeId);
        await service.checkin(
          workingCopyId: workingCopyId,
          filePath: file.path,
          fileName: 'original.docx',
          comment: 'Reviewed calculations',
          major: true,
        );
        await service.cancel(workingCopyId);

        expect(requests.map((r) => r.url.queryParameters['objectId']), [
          nodeId,
          workingCopyId,
          workingCopyId,
        ]);
        expect(requests[0].bodyFields['cmisaction'], 'checkOut');
        final multipart = requests[1].body;
        expect(multipart, contains('name="cmisaction"'));
        expect(multipart, contains('checkIn'));
        expect(multipart, contains('name="major"'));
        expect(multipart, contains('true'));
        expect(multipart, contains('Reviewed calculations'));
        expect(multipart, contains('filename="original.docx"'));
        expect(multipart, contains('edited document'));
        expect(requests[2].bodyFields['cmisaction'], 'cancelCheckOut');
      } finally {
        service.dispose();
        await directory.delete(recursive: true);
      }
    },
  );

  test('rejects blank version comments before uploading', () async {
    final service = ClassicCheckoutService(
      baseUrl,
      token,
      client: MockClient((_) async => fail('No request expected')),
    );
    await expectLater(
      service.checkin(
        workingCopyId: workingCopyId,
        filePath: 'unused',
        fileName: 'unused.docx',
        comment: '  ',
        major: false,
      ),
      throwsArgumentError,
    );
    service.dispose();
  });

  test('does not expose a signing checkout as a manual checkout', () async {
    var requests = 0;
    final service = ClassicCheckoutService(
      baseUrl,
      token,
      client: MockClient((_) async {
        requests++;
        return http.Response(
          jsonEncode({
            'entry': {
              'aspectNames': ['evsign:signingInProgress'],
            },
          }),
          200,
        );
      }),
    );
    await expectLater(service.getState(nodeId), throwsStateError);
    expect(requests, 1);
    service.dispose();
  });

  test('streams the private working copy into an editable file', () async {
    final service = ClassicCheckoutService(
      baseUrl,
      token,
      client: MockClient((request) async {
        expect(request.url.queryParameters['objectId'], workingCopyId);
        expect(request.url.queryParameters['cmisselector'], 'content');
        return http.Response('working content', 200);
      }),
    );
    final directory = await Directory.systemTemp.createTemp('working_copy_');
    try {
      final file = File('${directory.path}/working.docx');
      await service.downloadWorkingCopyToFile(workingCopyId, file);
      expect(await file.readAsString(), 'working content');
    } finally {
      service.dispose();
      await directory.delete(recursive: true);
    }
  });
}
