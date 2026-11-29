import 'dart:async';

import 'package:http/http.dart' show ClientException;

bool isNetworkFailure(Object error) =>
    error is TimeoutException || error is ClientException;
