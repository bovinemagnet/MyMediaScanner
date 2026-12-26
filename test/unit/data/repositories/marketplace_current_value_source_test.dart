/// Tests for the PriceCharting half of [MarketplaceCurrentValueSource],
/// from the HTTP response to the price.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/remote/api/pricecharting/pricecharting_api.dart';
import 'package:mymediascanner/data/repositories/marketplace_current_value_source.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.body);

  final Map<String, Object?> body;
  late Uri requested;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requested = options.uri;
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _StubAdapter adapter;

  MarketplaceCurrentValueSource sourceAnswering(Map<String, Object?> body) {
    adapter = _StubAdapter(body);
    final dio = Dio(BaseOptions(baseUrl: 'https://prices.test/api'))
      ..httpClientAdapter = adapter;
    return MarketplaceCurrentValueSource(
      discogsApi: null,
      priceChartingApi: PriceChartingApi(dio),
      priceChartingToken: 'token-1',
    );
  }

  test('looks a game up by its barcode, with the token', () async {
    final source = sourceAnswering({
      'status': 'success',
      'id': '6910',
      'cib-price': 42995,
      'loose-price': 16500,
    });

    final price =
        await source.lookupGamePrice(barcode: '045496830434', fetchedAt: 1);

    expect(price?.value, 429.95);
    expect(adapter.requested.path, '/api/product');
    expect(adapter.requested.queryParameters,
        {'t': 'token-1', 'upc': '045496830434'});
  });

  test('accepts a numeric product id', () async {
    final source = sourceAnswering(
        {'status': 'success', 'id': 6910, 'cib-price': 42995});

    final price =
        await source.lookupGamePrice(barcode: '045496830434', fetchedAt: 1);

    expect(price?.value, 429.95);
  });

  test('fails when the lookup is refused', () async {
    // Taken for "no price", it would clear the value stored earlier.
    final source = sourceAnswering(
        {'status': 'error', 'error-message': 'Access token is invalid'});

    await expectLater(
      source.lookupGamePrice(barcode: '045496830434', fetchedAt: 1),
      throwsException,
    );
  });
}
