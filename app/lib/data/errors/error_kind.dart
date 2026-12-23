import 'dart:async' show TimeoutException;
import 'dart:io';

import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:http/http.dart' show ClientException;
import 'package:just_audio/just_audio.dart'
    show PlayerException, PlayerInterruptedException;

import '../../domain/episode_player.dart';
import '../../domain/recent_errors.dart';
import '../player/native_effects_engine.dart' show NativeEngineError;

/// The kind recorded for [error] (S15): a fixed name from
/// [recentErrorKinds], chosen by `is` checks. Nothing the error carries (its
/// message, its type's name) ends up in the result, so an error cannot put
/// text of its own in the record: an unknown one is `Error`, `Exception` or
/// `Other`.
String errorKind(Object error) {
  // Subtypes before their parents.
  if (error is AudioConnectionLost) return 'AudioConnectionLost';
  if (error is AudioStartTimeout) return 'AudioStartTimeout';
  if (error is LocalFileUnavailable) return 'LocalFileUnavailable';
  if (error is PlayerInterruptedException) return 'PlayerInterruptedException';
  if (error is PlayerException) return 'PlayerException';
  if (error is NativeEngineError) return 'NativeEngineError';
  if (error is MissingPluginException) return 'MissingPluginException';
  if (error is PlatformException) return 'PlatformException';
  if (error is FormatException) return 'FormatException';
  if (error is StateError) return 'StateError';
  if (error is RangeError) return 'RangeError';
  if (error is ArgumentError) return 'ArgumentError';
  if (error is TypeError) return 'TypeError';
  if (error is NoSuchMethodError) return 'NoSuchMethodError';
  if (error is UnimplementedError) return 'UnimplementedError';
  if (error is UnsupportedError) return 'UnsupportedError';
  if (error is AssertionError) return 'AssertionError';
  if (error is TimeoutException) return 'TimeoutException';
  if (error is SocketException) return 'SocketException';
  if (error is HandshakeException) return 'HandshakeException';
  if (error is TlsException) return 'TlsException';
  if (error is HttpException) return 'HttpException';
  if (error is FileSystemException) return 'FileSystemException';
  if (error is ClientException) return 'ClientException';
  if (error is OutOfMemoryError) return 'OutOfMemoryError';
  if (error is StackOverflowError) return 'StackOverflowError';
  if (error is ConcurrentModificationError) {
    return 'ConcurrentModificationError';
  }
  if (error is Error) return 'Error';
  if (error is Exception) return 'Exception';
  return otherErrorKind;
}

/// The kind and code recorded for [error]. The code comes from a typed field
/// only: a `PlayerException`'s number (a `NativeEngineError` has none: its
/// code is text from the platform), or a `PlatformException`'s code when it
/// is a short token ([isValidErrorCode]); never from a message.
({String kind, String? code}) errorKindAndCode(Object error) {
  String? code;
  if (error is PlayerException) {
    code = '${error.code}';
  } else if (error is PlatformException) {
    code = error.code;
  }
  return (
    kind: errorKind(error),
    code: code != null && isValidErrorCode(code) ? code : null,
  );
}
