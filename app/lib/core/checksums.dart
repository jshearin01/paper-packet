import 'dart:io';

import 'package:crypto/crypto.dart';

/// SHA-256 helpers for manifest verification (spec 8.3). A packet is
/// verified per file: one bad file never blocks the rest (spec 6.10).

Future<String> sha256File(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}

String sha256Bytes(List<int> bytes) => sha256.convert(bytes).toString();
