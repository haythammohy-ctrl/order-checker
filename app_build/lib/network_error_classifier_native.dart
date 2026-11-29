import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;

bool isNetworkFailure(Object error) =>
    error is SocketException ||
    error is HttpException ||
    error is TimeoutException ||
    error is ClientException;
