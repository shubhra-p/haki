import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haki/models/models.dart';
import 'package:haki/services/tts/tts.dart';

class MockCloudTtsEngine implements TtsEngine {
  final List<TtsRequest> recordedRequests = [];
  bool stopped = false;
  final StreamController<TtsState> _controller =
      StreamController<TtsState>.broadcast();

  @override
  String get engineId => 'mock_cloud_tts';

  @override
  String get displayName => 'Mock Cloud TTS';

  @override
  Stream<TtsState> get stateStream => _controller.stream;

  @override
  Future<TtsSpeakResult> speak(TtsRequest request) async {
    recordedRequests.add(request);
    _controller.add(TtsState.speaking);
    _controller.add(TtsState.idle);
    return const TtsSpeakResult.ok();
  }

  @override
  Future<void> stop() async {
    stopped = true;
    _controller.add(TtsState.idle);
  }

  @override
  Future<bool> isLanguageAvailable(String languageTag) async => true;

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TtsLanguageResolver', () {
    const resolver = TtsLanguageResolver();
    final now = DateTime.now();

    test('detects non-Latin scripts deterministically', () {
      expect(resolver.resolveLanguageTag('食べる'), equals('ja-JP'));
      expect(resolver.resolveLanguageTag('テスト'), equals('ja-JP'));
      expect(resolver.resolveLanguageTag('안녕하세요'), equals('ko-KR'));
      expect(resolver.resolveLanguageTag('नमस्ते'), equals('hi-IN'));
      expect(resolver.resolveLanguageTag('مرحبا'), equals('ar-SA'));
      expect(resolver.resolveLanguageTag('привет'), equals('ru-RU'));
      expect(resolver.resolveLanguageTag('你好'), equals('zh-CN'));
    });

    test('disambiguates Kanji vs Chinese using deck metadata', () {
      final jpDeck = Deck(
        id: 'd1',
        name: 'JLPT N4',
        sourceLanguage: 'Japanese',
        targetLanguage: 'English',
        createdAt: now,
        updatedAt: now,
      );
      final cnDeck = Deck(
        id: 'd2',
        name: 'HSK 1',
        sourceLanguage: 'Mandarin',
        targetLanguage: 'English',
        createdAt: now,
        updatedAt: now,
      );

      expect(resolver.resolveLanguageTag('約束', deck: jpDeck), equals('ja-JP'));
      expect(resolver.resolveLanguageTag('朋友', deck: cnDeck), equals('zh-CN'));
    });

    test('resolves Latin-script decks regardless of source/target convention',
        () {
      // CSV import / seeder convention: learned language in sourceLanguage
      final csvSpanishDeck = Deck(
        id: 'd1',
        name: 'Spanish Vocab',
        sourceLanguage: 'Spanish',
        targetLanguage: 'English',
        createdAt: now,
        updatedAt: now,
      );
      expect(
        resolver.resolveLanguageTag('Sobremesa', deck: csvSpanishDeck),
        equals('es-ES'),
      );

      // Manual deck creation convention: native in sourceLanguage ('EN'), learned in targetLanguage ('ES')
      final manualFrenchDeck = Deck(
        id: 'd2',
        name: 'Daily Vocab',
        sourceLanguage: 'EN',
        targetLanguage: 'FR',
        createdAt: now,
        updatedAt: now,
      );
      expect(
        resolver.resolveLanguageTag('Bonjour', deck: manualFrenchDeck),
        equals('fr-FR'),
      );

      // Name-based inference when language metadata is omitted
      final inferredDeck = Deck(
        id: 'd3',
        name: 'German Core 500',
        createdAt: now,
        updatedAt: now,
      );
      expect(
        resolver.resolveLanguageTag('Guten Morgen', deck: inferredDeck),
        equals('de-DE'),
      );
    });

    test('normalizes BCP-47 tags directly', () {
      expect(resolver.mapLanguageToBcp47('es-mx'), equals('es-MX'));
      expect(resolver.mapLanguageToBcp47('pt-br'), equals('pt-BR'));
      expect(resolver.mapLanguageToBcp47('General'), isNull);
    });
  });

  group('AndroidNativeTtsEngine', () {
    const channelName = 'com.example.haki/tts_test';
    const channel = MethodChannel(channelName);

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
        'invokes native speak, stop, and isLanguageAvailable via MethodChannel',
        () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'isLanguageAvailable') return true;
        return true;
      });

      final engine = AndroidNativeTtsEngine(channel: channel);
      final states = <TtsState>[];
      final sub = engine.stateStream.listen(states.add);

      final result = await engine.speak(
        const TtsRequest(
          text: 'Hola',
          languageTag: 'es-ES',
          speechRate: 0.9,
          pitch: 1.0,
        ),
      );
      expect(result.success, isTrue);
      expect(calls.single.method, equals('speak'));
      expect(calls.single.arguments, {
        'text': 'Hola',
        'languageTag': 'es-ES',
        'speechRate': 0.9,
        'pitch': 1.0,
      });

      // Simulate native UtteranceProgressListener callbacks
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      await messenger.handlePlatformMessage(
        channelName,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('onStart', 'haki_tts_1')),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        channelName,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('onDone', 'haki_tts_1')),
        (_) {},
      );

      await Future<void>.delayed(Duration.zero);
      expect(states, equals([TtsState.speaking, TtsState.idle]));

      expect(await engine.isLanguageAvailable('es-ES'), isTrue);
      await engine.stop();
      expect(calls.last.method, equals('stop'));

      await sub.cancel();
      await engine.dispose();
    });

    test('maps PlatformException and MissingPluginException gracefully',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'speak') {
          throw PlatformException(
            code: 'LANGUAGE_MISSING_DATA',
            message: 'Voice data missing',
          );
        }
        return true;
      });

      final engine = AndroidNativeTtsEngine(channel: channel);
      final missingResult = await engine.speak(
        const TtsRequest(text: '約束', languageTag: 'ja-JP'),
      );
      expect(missingResult.success, isFalse);
      expect(missingResult.errorCode, equals(TtsErrorCode.languageMissingData));
      expect(missingResult.errorMessage, equals('Voice data missing'));

      // Empty text fails without touching platform channel
      final emptyResult = await engine.speak(const TtsRequest(text: '   '));
      expect(emptyResult.success, isFalse);
      expect(emptyResult.errorCode, equals(TtsErrorCode.emptyText));

      // MissingPluginException on unsupported platforms
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final unsupportedResult = await engine.speak(
        const TtsRequest(text: 'Hello', languageTag: 'en-US'),
      );
      expect(unsupportedResult.success, isFalse);
      expect(
        unsupportedResult.errorCode,
        equals(TtsErrorCode.platformNotSupported),
      );

      await engine.dispose();
    });
  });

  group('TtsService modular engine swapping', () {
    test('delegates speakCard and stop to any injected TtsEngine', () async {
      final cloudEngine = MockCloudTtsEngine();
      final service = TtsService(engine: cloudEngine);
      final now = DateTime.now();

      final deck = Deck(
        id: 'd1',
        name: 'Japanese JLPT N4',
        sourceLanguage: 'Japanese',
        targetLanguage: 'English',
        createdAt: now,
        updatedAt: now,
      );
      final card = FlashCard(
        id: 'c1',
        deckId: 'd1',
        word: '約束',
        meaning: 'promise',
        createdAt: now,
        updatedAt: now,
      );

      final result = await service.speakCard(card, deck: deck);
      expect(result.success, isTrue);
      expect(cloudEngine.recordedRequests, hasLength(1));
      expect(cloudEngine.recordedRequests.single.text, equals('約束'));
      expect(cloudEngine.recordedRequests.single.languageTag, equals('ja-JP'));

      await service.stop();
      expect(cloudEngine.stopped, isTrue);

      await service.dispose();
    });
  });
}
