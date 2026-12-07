import 'dart:async';
import 'package:flutter/services.dart';

import 'tts_engine.dart';

/// [TtsEngine] backed by Android's built-in `android.speech.tts.TextToSpeech`
/// via the `com.example.haki/tts` platform channel.
class AndroidNativeTtsEngine implements TtsEngine {
  static const String defaultChannelName = 'com.example.haki/tts';

  final MethodChannel _channel;
  final StreamController<TtsState> _stateController =
      StreamController<TtsState>.broadcast();
  bool _isDisposed = false;

  AndroidNativeTtsEngine({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(defaultChannelName) {
    _channel.setMethodCallHandler(_handleNativeCallback);
  }

  @override
  String get engineId => 'android_native';

  @override
  String get displayName => 'Android Native TTS';

  @override
  Stream<TtsState> get stateStream => _stateController.stream;

  Future<dynamic> _handleNativeCallback(MethodCall call) async {
    switch (call.method) {
      case 'onStart':
        _emitState(TtsState.speaking);
        break;
      case 'onDone':
        _emitState(TtsState.idle);
        break;
      case 'onError':
        _emitState(TtsState.error);
        _emitState(TtsState.idle);
        break;
    }
    return null;
  }

  void _emitState(TtsState state) {
    if (!_isDisposed && !_stateController.isClosed) {
      _stateController.add(state);
    }
  }

  @override
  Future<TtsSpeakResult> speak(TtsRequest request) async {
    final text = request.text.trim();
    if (text.isEmpty) {
      return const TtsSpeakResult.failure(
        TtsErrorCode.emptyText,
        'Nothing to pronounce for this card.',
      );
    }

    try {
      await _channel.invokeMethod<bool>('speak', <String, dynamic>{
        'text': text,
        'languageTag': request.languageTag,
        'speechRate': request.speechRate,
        'pitch': request.pitch,
      });
      return const TtsSpeakResult.ok();
    } on MissingPluginException {
      _emitState(TtsState.idle);
      return const TtsSpeakResult.failure(
        TtsErrorCode.platformNotSupported,
        'Native Text-to-Speech is currently only available on Android.',
      );
    } on PlatformException catch (e) {
      _emitState(TtsState.idle);
      return TtsSpeakResult.failure(
        _mapErrorCode(e.code),
        e.message ?? 'Text-to-Speech playback failed.',
      );
    } catch (_) {
      _emitState(TtsState.idle);
      return const TtsSpeakResult.failure(
        TtsErrorCode.playbackFailed,
        'Unable to play pronunciation.',
      );
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<bool>('stop');
    } on MissingPluginException {
      // No-op on non-Android platforms / unit tests without native host.
    } on PlatformException {
      // Ignore stop failures cleanly.
    } finally {
      _emitState(TtsState.idle);
    }
  }

  @override
  Future<bool> isLanguageAvailable(String languageTag) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'isLanguageAvailable',
        <String, dynamic>{'languageTag': languageTag},
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;
    _channel.setMethodCallHandler(null);
    await stop();
    await _stateController.close();
  }

  TtsErrorCode _mapErrorCode(String code) {
    switch (code) {
      case 'EMPTY_TEXT':
        return TtsErrorCode.emptyText;
      case 'TTS_INIT_FAILED':
        return TtsErrorCode.engineUnavailable;
      case 'LANGUAGE_MISSING_DATA':
        return TtsErrorCode.languageMissingData;
      case 'LANGUAGE_NOT_SUPPORTED':
        return TtsErrorCode.languageNotSupported;
      default:
        return TtsErrorCode.playbackFailed;
    }
  }
}
