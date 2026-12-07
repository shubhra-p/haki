/// Playback states emitted by a [TtsEngine].
enum TtsState {
  idle,
  speaking,
  error,
}

/// Typed failure reasons returned by [TtsEngine.speak].
enum TtsErrorCode {
  emptyText,
  engineUnavailable,
  languageMissingData,
  languageNotSupported,
  platformNotSupported,
  playbackFailed,
}

/// Immutable request payload passed to any [TtsEngine] implementation
/// (Android native TTS, future cloud TTS providers, etc.).
class TtsRequest {
  final String text;
  final String? languageTag;
  final double speechRate;
  final double pitch;

  const TtsRequest({
    required this.text,
    this.languageTag,
    this.speechRate = 0.92,
    this.pitch = 1.0,
  });
}

/// Outcome of a speech synthesis request.
class TtsSpeakResult {
  final bool success;
  final TtsErrorCode? errorCode;
  final String? errorMessage;

  const TtsSpeakResult._({
    required this.success,
    this.errorCode,
    this.errorMessage,
  });

  const TtsSpeakResult.ok() : this._(success: true);

  const TtsSpeakResult.failure(
    TtsErrorCode code,
    String message,
  ) : this._(
          success: false,
          errorCode: code,
          errorMessage: message,
        );
}

/// Modular abstraction for Text-to-Speech providers.
///
/// Implement this interface to plug in additional engines (e.g., Google Cloud TTS,
/// Azure Neural TTS, ElevenLabs, OpenAI Audio) without changing UI or state callers.
abstract interface class TtsEngine {
  /// Stable identifier for this engine (e.g., `'android_native'`, `'cloud_tts'`).
  String get engineId;

  /// Human-readable engine label for future provider selection settings.
  String get displayName;

  /// Broadcast stream of playback state transitions.
  Stream<TtsState> get stateStream;

  /// Speaks [request], interrupting any active utterance if supported.
  Future<TtsSpeakResult> speak(TtsRequest request);

  /// Stops active speech playback immediately.
  Future<void> stop();

  /// Checks whether the engine supports a given BCP-47 [languageTag].
  Future<bool> isLanguageAvailable(String languageTag);

  /// Releases native or network resources held by the engine.
  Future<void> dispose();
}
