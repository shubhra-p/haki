import '../../models/deck.dart';

/// Resolves the most appropriate BCP-47 language tag (e.g., `'ja-JP'`, `'es-ES'`)
/// for pronouncing a flashcard's target word.
class TtsLanguageResolver {
  const TtsLanguageResolver();

  static final RegExp _kanaPattern =
      RegExp(r'[\u3040-\u309F\u30A0-\u30FF\uFF65-\uFF9F]');
  static final RegExp _cjkPattern = RegExp(r'[\u4E00-\u9FFF]');
  static final RegExp _hangulPattern =
      RegExp(r'[\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F]');
  static final RegExp _cyrillicPattern = RegExp(r'[\u0400-\u04FF]');
  static final RegExp _devanagariPattern = RegExp(r'[\u0900-\u097F]');
  static final RegExp _arabicPattern = RegExp(r'[\u0600-\u06FF]');
  static final RegExp _thaiPattern = RegExp(r'[\u0E00-\u0E7F]');
  static final RegExp _bcp47Pattern =
      RegExp(r'^[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8})+$');

  static const Map<String, String> _languageMap = {
    'en': 'en-US',
    'eng': 'en-US',
    'english': 'en-US',
    'es': 'es-ES',
    'spa': 'es-ES',
    'spanish': 'es-ES',
    'español': 'es-ES',
    'ja': 'ja-JP',
    'jp': 'ja-JP',
    'jpn': 'ja-JP',
    'japanese': 'ja-JP',
    'jlpt': 'ja-JP',
    'fr': 'fr-FR',
    'fra': 'fr-FR',
    'french': 'fr-FR',
    'français': 'fr-FR',
    'de': 'de-DE',
    'deu': 'de-DE',
    'ger': 'de-DE',
    'german': 'de-DE',
    'deutsch': 'de-DE',
    'it': 'it-IT',
    'ita': 'it-IT',
    'italian': 'it-IT',
    'italiano': 'it-IT',
    'zh': 'zh-CN',
    'cn': 'zh-CN',
    'chi': 'zh-CN',
    'zho': 'zh-CN',
    'chinese': 'zh-CN',
    'mandarin': 'zh-CN',
    'cantonese': 'zh-HK',
    'ko': 'ko-KR',
    'kr': 'ko-KR',
    'kor': 'ko-KR',
    'korean': 'ko-KR',
    'pt': 'pt-BR',
    'por': 'pt-BR',
    'portuguese': 'pt-BR',
    'ru': 'ru-RU',
    'rus': 'ru-RU',
    'russian': 'ru-RU',
    'uk': 'uk-UA',
    'ukrainian': 'uk-UA',
    'hi': 'hi-IN',
    'hin': 'hi-IN',
    'hindi': 'hi-IN',
    'ar': 'ar-SA',
    'ara': 'ar-SA',
    'arabic': 'ar-SA',
    'nl': 'nl-NL',
    'dutch': 'nl-NL',
    'tr': 'tr-TR',
    'turkish': 'tr-TR',
    'pl': 'pl-PL',
    'polish': 'pl-PL',
    'sv': 'sv-SE',
    'swedish': 'sv-SE',
    'vi': 'vi-VN',
    'vietnamese': 'vi-VN',
    'th': 'th-TH',
    'thai': 'th-TH',
    'id': 'id-ID',
    'indonesian': 'id-ID',
  };

  /// Determines the BCP-47 tag for [text] given optional [deck] metadata.
  ///
  /// Uses Unicode script detection first for non-Latin writing systems, then
  /// resolves from [Deck.sourceLanguage], [Deck.targetLanguage], and [Deck.name].
  String? resolveLanguageTag(String text, {Deck? deck}) {
    final trimmed = text.trim();

    // 1. Deterministic script-based detection for non-Latin scripts.
    if (_kanaPattern.hasMatch(trimmed)) {
      return 'ja-JP';
    }
    if (_hangulPattern.hasMatch(trimmed)) {
      return 'ko-KR';
    }
    if (_devanagariPattern.hasMatch(trimmed)) {
      return 'hi-IN';
    }
    if (_arabicPattern.hasMatch(trimmed)) {
      return 'ar-SA';
    }
    if (_thaiPattern.hasMatch(trimmed)) {
      return 'th-TH';
    }
    if (_cyrillicPattern.hasMatch(trimmed)) {
      if (_mentionsLanguage(deck, const ['ukrainian', 'uk'])) {
        return 'uk-UA';
      }
      return 'ru-RU';
    }
    if (_cjkPattern.hasMatch(trimmed)) {
      if (_mentionsLanguage(deck, const ['japanese', 'jp', 'ja', 'jlpt'])) {
        return 'ja-JP';
      }
      if (_mentionsLanguage(deck, const ['cantonese'])) {
        return 'zh-HK';
      }
      return 'zh-CN';
    }

    // 2. Deck metadata resolution.
    // CSV import & seeder store the learned language in `sourceLanguage` and
    // explanation language ('English') in `targetLanguage`.
    // Manual deck creation hints `EN` -> `ES` (`sourceLanguage` -> `targetLanguage`).
    // Prioritizing whichever side is non-English seamlessly handles both flows.
    final srcTag = mapLanguageToBcp47(deck?.sourceLanguage);
    final tgtTag = mapLanguageToBcp47(deck?.targetLanguage);

    if (srcTag != null &&
        !_isEnglish(srcTag) &&
        (tgtTag == null || _isEnglish(tgtTag))) {
      return srcTag;
    }
    if (tgtTag != null &&
        !_isEnglish(tgtTag) &&
        (srcTag == null || _isEnglish(srcTag))) {
      return tgtTag;
    }
    if (srcTag != null && tgtTag != null) {
      final fromName = _inferFromDeckName(deck?.name);
      if (fromName != null && (fromName == srcTag || fromName == tgtTag)) {
        return fromName;
      }
      return srcTag;
    }

    return srcTag ?? tgtTag ?? _inferFromDeckName(deck?.name);
  }

  /// Maps a language name or code (e.g., `'Spanish'`, `'es'`, `'ja-JP'`)
  /// into a normalized BCP-47 tag, or `null` if unknown / `'General'`.
  String? mapLanguageToBcp47(String? rawLanguage) {
    if (rawLanguage == null) return null;
    final cleaned = rawLanguage.trim();
    if (cleaned.isEmpty) return null;

    final lower = cleaned.toLowerCase();
    if (lower == 'general' || lower == 'other' || lower == 'unknown') {
      return null;
    }

    final mapped = _languageMap[lower];
    if (mapped != null) return mapped;

    if (_bcp47Pattern.hasMatch(cleaned)) {
      final parts = cleaned.split('-');
      if (parts.length == 2) {
        return '${parts[0].toLowerCase()}-${parts[1].toUpperCase()}';
      }
      return cleaned;
    }

    return null;
  }

  bool _isEnglish(String bcp47Tag) => bcp47Tag.toLowerCase().startsWith('en-');

  bool _mentionsLanguage(Deck? deck, List<String> keywords) {
    if (deck == null) return false;
    final combined =
        '${deck.sourceLanguage ?? ''} ${deck.targetLanguage ?? ''} ${deck.name}'
            .toLowerCase();
    for (final kw in keywords) {
      if (RegExp('\\b${RegExp.escape(kw)}\\b').hasMatch(combined)) {
        return true;
      }
    }
    return false;
  }

  String? _inferFromDeckName(String? deckName) {
    if (deckName == null || deckName.trim().isEmpty) return null;
    final lower = deckName.toLowerCase();
    for (final entry in _languageMap.entries) {
      if (entry.key.length < 3) {
        continue; // Avoid false matches on 2-letter codes
      }
      if (RegExp('\\b${RegExp.escape(entry.key)}\\b').hasMatch(lower)) {
        return entry.value;
      }
    }
    return null;
  }
}
