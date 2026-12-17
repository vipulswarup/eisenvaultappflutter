import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

import 'package:eisenvaultappflutter/models/browse_item.dart';
import 'package:eisenvaultappflutter/screens/browse/document_details_screen.dart';
import 'package:eisenvaultappflutter/services/document/document_version_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _VersionPicker extends FileSelectorPlatform {
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => XFile.fromData(
    Uint8List.fromList([1]),
    path: 'replacement.pdf',
    name: 'replacement.pdf',
  );
}

void main() {
  testWidgets('details preserves versions while retrying a later page', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var attempts = 0;
    var currentOpened = false;
    String? openedVersion;

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: DocumentDetailsScreen(
              document: const BrowseItem(
                id: 'file',
                name: 'Quarterly report.pdf',
                type: 'document',
              ),
              folderPath: const ['Home', 'Finance', 'Reports'],
              versions: DocumentVersionService(
                baseUrl: 'https://repository.example',
                authToken: 'fixture',
                instanceType: 'Angora',
                customerHostname: 'tenant.example',
              ),
              openCurrent: () async => currentOpened = true,
              openVersion: (version) async => openedVersion = version.id,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Home / Finance / Reports'), findsOneWidget);
        expect(find.text('Version 2 · Current'), findsOneWidget);
        await tester.tap(find.text('Preview current document'));
        await tester.pumpAndSettle();
        expect(currentOpened, isTrue);

        await tester.tap(find.text('Load more versions'));
        await tester.pumpAndSettle();
        expect(find.text('Version 2 · Current'), findsOneWidget);
        expect(find.text('Couldn’t load version history.'), findsOneWidget);
        await tester.tap(find.text('Retry version history'));
        await tester.pumpAndSettle();

        final preview = find.byTooltip('Preview version 1');
        await tester.ensureVisible(preview);
        await tester.tap(preview);
        await tester.pumpAndSettle();
        expect(openedVersion, 'older');
        expect(find.text('Load more versions'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      () => MockClient((request) async {
        final first = request.url.queryParameters['page'] == '1';
        if (!first && ++attempts == 1) return http.Response('', 503);
        return http.Response(
          jsonEncode({
            'meta': {'has_more': first},
            'data': [
              {
                'id': first ? 'current' : 'older',
                'version_number': first ? 2 : 1,
                'is_current': first,
              },
            ],
          }),
          200,
        );
      }),
    );
  });
  testWidgets('confirms the replacement and refreshes the current version', (
    tester,
  ) async {
    final picker = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _VersionPicker();
    addTearDown(() => FileSelectorPlatform.instance = picker);

    final complete = Completer<void>();
    var version = 1;
    String? comment;
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: DocumentDetailsScreen(
              document: const BrowseItem(
                id: 'file',
                name: 'Original.pdf',
                type: 'document',
              ),
              folderPath: const ['Home'],
              versions: DocumentVersionService(
                baseUrl: 'https://repository.example',
                authToken: 'fixture',
                instanceType: 'Angora',
                customerHostname: 'tenant.example',
              ),
              openCurrent: () async {},
              openVersion: (_) async {},
              canUploadVersion: Future.value(true),
              uploadVersion: (file, note, _) async {
                expect(file.name, 'replacement.pdf');
                comment = note;
                await complete.future;
                version = 2;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Version 1 · Current'), findsOneWidget);

        await tester.tap(find.text('Upload new version'));
        await tester.pumpAndSettle();
        expect(find.textContaining('replacement.pdf'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Updated content');
        await tester.tap(find.text('Upload version'));
        await tester.pump();
        expect(comment, 'Updated content');
        expect(find.byType(LinearProgressIndicator), findsOneWidget);

        complete.complete();
        await tester.pumpAndSettle();
        expect(find.text('Version 2 · Current'), findsOneWidget);
        expect(find.text('Version 1'), findsOneWidget);
        expect(find.text('New version uploaded.'), findsOneWidget);
      },
      () => MockClient(
        (_) async => http.Response(
          jsonEncode({
            'meta': {'has_more': false},
            'data': [
              for (var index = version; index > 0; index--)
                {
                  'id': '$index',
                  'version_number': index,
                  'is_current': index == version,
                },
            ],
          }),
          200,
        ),
      ),
    );
  });
}
