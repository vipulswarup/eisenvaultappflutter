import 'dart:async';
import 'dart:convert';

import 'package:eisenvaultappflutter/screens/search/search_screen_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _page(int count, String prefix) => http.Response(
  jsonEncode({
    'data': List.generate(count, (index) => {'id': '$prefix-$index'}),
  }),
  200,
);

SearchScreenController _controller() => SearchScreenController(
  baseUrl: 'https://docs.example',
  authToken: 'token',
  instanceType: 'angora',
  onStateChanged: () {},
);

void main() {
  test(
    'a failed second page preserves the first page and can be retried',
    () async {
      var attempts = 0;
      await http.runWithClient(
        () async {
          final controller = _controller();
          await controller.search('invoice');
          expect(controller.results, hasLength(50));
          expect(controller.hasMore, isTrue);
          await controller.loadMore();
          expect(controller.results, hasLength(50));
          expect(controller.error, isNotNull);
          await controller.retry();
          expect(controller.results, hasLength(51));
          expect(controller.hasMore, isFalse);
          expect(controller.error, isNull);
        },
        () => MockClient((request) async {
          if (request.url.queryParameters['page'] == '1')
            return _page(50, 'first');
          return ++attempts == 1 ? http.Response('', 503) : _page(1, 'second');
        }),
      );
    },
  );

  test(
    'an older search and a cleared search cannot repopulate results',
    () async {
      final old = Completer<http.Response>();
      final cleared = Completer<http.Response>();
      await http.runWithClient(
        () async {
          final controller = _controller();
          final slowSearch = controller.search('old');
          await controller.search('new');
          old.complete(_page(1, 'old'));
          await slowSearch;
          expect(controller.results.single.id, 'new-0');

          final clearedSearch = controller.search('cleared');
          controller.clearResults();
          cleared.complete(_page(1, 'cleared'));
          await clearedSearch;
          expect(controller.results, isEmpty);
          expect(controller.isLoading, isFalse);
        },
        () => MockClient((request) async {
          return switch (request.url.queryParameters['name']) {
            'old' => old.future,
            'cleared' => cleared.future,
            _ => _page(1, 'new'),
          };
        }),
      );
    },
  );
}
