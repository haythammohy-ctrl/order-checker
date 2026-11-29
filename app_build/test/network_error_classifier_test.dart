import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:order_checker/network_error_classifier_native.dart';

void main() {
  test('classifies socket, timeout, and HTTP client failures as network errors', () {
    expect(isNetworkFailure(const SocketException('offline')), isTrue);
    expect(isNetworkFailure(TimeoutException('timed out')), isTrue);
    expect(isNetworkFailure(ClientException('connection failed')), isTrue);
    expect(isNetworkFailure(StateError('invalid payload')), isFalse);
  });
}
