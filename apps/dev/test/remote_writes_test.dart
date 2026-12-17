import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:table_dev/remote_writes.dart';
import 'package:table_dev/stats_screen.dart' show parseAmount;

void main() {
  const writes = {'panel_set_menu_item_available', 'panel_add_order_item'};

  test('zapis zdalnego panelu: funkcje z listy, tabele i pliki; odczyty i funkcje TableDev nie', () {
    bool w(String method, String path) => RemoteWrites.isWrite(method, path, writes);
    expect(w('POST', '/rest/v1/rpc/panel_set_menu_item_available'), isTrue);
    expect(w('POST', '/rest/v1/rpc/panel_sales_stats'), isFalse);
    expect(w('POST', '/rest/v1/rpc/dev_remote_keep'), isFalse);
    expect(w('GET', '/rest/v1/menu_items'), isFalse);
    expect(w('PATCH', '/rest/v1/restaurants'), isTrue);
    expect(w('DELETE', '/rest/v1/menu_items'), isTrue);
    expect(w('POST', '/storage/v1/object/menu-photos/r1/a.jpg'), isTrue);
    expect(w('POST', '/storage/v1/object/sign/menu-photos/r1/a.jpg'), isFalse);
    expect(w('POST', '/storage/v1/object/list/menu-photos'), isFalse);
    expect(w('GET', '/storage/v1/object/authenticated/floor-plans/a.png'), isFalse);
    expect(w('POST', '/functions/v1/fraud-ip'), isFalse);
    // Bez listy funkcji (nie udało się jej pobrać) funkcje nie dają sygnału.
    expect(RemoteWrites.isWrite('POST', '/rest/v1/rpc/panel_add_order_item', const {}), isFalse);
  });

  test('sygnał tylko w czasie sesji i po udanym zapisie', () async {
    var status = 204;
    final client = RemoteWrites(MockClient((_) async => http.Response('', status)));
    RemoteWrites.writeFunctions = writes;
    addTearDown(() {
      RemoteWrites.active = false;
      RemoteWrites.writeFunctions = const {};
    });
    var signals = 0;
    final sub = RemoteWrites.stream.listen((_) => signals++);
    addTearDown(sub.cancel);
    final url = Uri.parse('https://x.supabase.co/rest/v1/rpc/panel_set_menu_item_available');

    await client.post(url);
    await Future<void>.delayed(Duration.zero);
    expect(signals, 0);

    RemoteWrites.active = true;
    await client.post(url);
    await client.get(Uri.parse('https://x.supabase.co/rest/v1/menu_items'));
    status = 400;
    await client.post(url);
    await Future<void>.delayed(Duration.zero);
    expect(signals, 1);
  });

  test('kwota po polsku w groszach', () {
    expect(parseAmount('1 234,50'), 123450);
    expect(parseAmount('49,99 zł'), 4999);
    expect(parseAmount('1200'), 120000);
    expect(parseAmount('12.5'), 1250);
    expect(parseAmount('1,234'), isNull);
    expect(parseAmount('abc'), isNull);
    expect(parseAmount(''), isNull);
  });
}
