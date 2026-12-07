import '../../models/deck.dart';
import '../../models/flash_card.dart';
import 'tts_engine.dart';
import 'tts_language_resolver.dart';

/// High-level Text-to-Speech coordinator for Haki.
///
/// Decouples UI widgets from concrete speech synthesis implementations so
/// providers such as Cloud TTS can be swapped in via [TtsEngine] without
/// modifying feature screens.
class TtsService {
  final TtsEngine _engine;
  final TtsLanguageResolver _languageResolver;

  TtsService({
    required TtsEngine engine,
    TtsLanguageResolver languageResolver = const TtsLanguageResolver(),
  })  : _engine = engine,
        _languageResolver = languageResolver;

  /// Currently configured synthesis engine.
  TtsEngine get activeEngine => _engine;

  /// Broadcast stream of playback state updates from [activeEngine].
  Stream<TtsState> get stateStream => _engine.stateStream;

  /// Pronounces [card.word] using language metadata from [deck] and script detection.
  Future<TtsSpeakResult> speakCard(
    FlashCard card, {
    Deck? deck,
    double speechRate = 0.92,
    double pitch = 1.0,
  }) {
    final languageTag = _languageResolver.resolveLanguageTag(
      card.word,
      deck: deck,
    );
    return speakText(
      card.word,
      languageTag: languageTag,
      speechRate: speechRate,
      pitch: pitch,
    );
  }

  /// Pronounces arbitrary [text] using an optional BCP-47 [languageTag].
  Future<TtsSpeakResult> speakText(
    String text, {
    String? languageTag,
    double speechRate = 0.92,
    double pitch = 1.0,
  }) {
    return _engine.speak(
      TtsRequest(
        text: text,
        languageTag: languageTag,
        speechRate: speechRate,
        pitch: pitch,
      ),
    );
  }

  /// Stops any active speech output.
  Future<void> stop() => _engine.stop();

  /// Checks whether the active engine supports [languageTag].
  Future<bool> isLanguageAvailable(String languageTag) =>
      _engine.isLanguageAvailable(languageTag);

  /// Releases resources owned by the active engine.
  Future<void> dispose() => _engine.dispose();
}
