import 'dart:async';
import 'dart:convert';

import 'package:eisenvaultappflutter/models/browse_item.dart';
import 'package:eisenvaultappflutter/screens/browse/browse_screen_controller.dart';
import 'package:eisenvaultappflutter/services/auth/auth_state_manager.dart';
import 'package:eisenvaultappflutter/services/offline/offline_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

class _OnlineRepository extends Fake implements OfflineManager {
  @override
  Future<bool> isOffline() async => false;

  @override
  Stream<bool> get onConnectivityChanged => const Stream.empty();
}

http.Response _page(String prefix, int count) => http.Response(
  jsonEncode({
    'status': 200,
    'data': [
      for (var i = 0; i < count; i++)
        {'id': '$prefix-$i', 'name': '$prefix-$i'},
    ],
  }),
  200,
);

void main() {
  testWidgets(
    'late folder page cannot change the destination contents or pagination',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const connectivity = MethodChannel(
        'dev.fluttercommunity.plus/connectivity',
      );
      messenger.setMockMethodCallHandler(connectivity, (_) async => ['wifi']);
      addTearDown(() => messenger.setMockMethodCallHandler(connectivity, null));

      final auth = AuthStateManager();
      addTearDown(auth.dispose);
      late BuildContext context;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: auth,
          child: MaterialApp(
            home: Builder(
              builder: (value) {
                context = value;
                return const Scaffold();
              },
            ),
          ),
        ),
      );
      final controller = BrowseScreenController(
        baseUrl: 'https://fixture.example',
        authToken: 'fixture',
        instanceType: 'angora',
        onStateChanged: null,
        context: context,
        scaffoldKey: GlobalKey<ScaffoldState>(),
        offlineManager: _OnlineRepository(),
      );
      addTearDown(controller.dispose);
      await tester.pump();

      const first = BrowseItem(id: 'first', name: 'First', type: 'folder');
      const second = BrowseItem(id: 'second', name: 'Second', type: 'folder');
      final requested = Completer<void>();
      final latePage = Completer<http.Response>();
      await http.runWithClient(
        () async {
          await controller.navigateToFolder(first);
          expect(controller.items, hasLength(25));
          final oldRequest = controller.loadMoreItems();
          await requested.future;
          await controller.navigateToFolder(second);
          latePage.complete(_page('stale', 25));
          await oldRequest;
          expect(controller.currentFolder?.id, second.id);
          expect(controller.items.map((item) => item.id), ['second-0']);
          expect(controller.hasMoreItems, isFalse);
          expect(controller.isLoadingMore, isFalse);
        },
        () => MockClient((request) async {
          if (request.url.path.contains('/second/')) return _page('second', 1);
          if (request.url.queryParameters['page'] == '2') {
            requested.complete();
            return latePage.future;
          }
          return _page('first', 25);
        }),
      );
    },
  );
}
