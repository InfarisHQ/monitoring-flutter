import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The user id as Guard receives it: the first 32 hex characters of
/// SHA-256 over `salt:id`. Enough to count distinct users per release,
/// not to recover the id.
String hashUserId(String id, {String? salt}) {
  final digest = sha256.convert(utf8.encode('${salt ?? ''}:$id'));
  return digest.toString().substring(0, 32);
}
