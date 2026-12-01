import 'package:flutter_test/flutter_test.dart';
import 'package:himnario_iump/core/services/global_audio_service.dart';

void main() {
  group('GlobalAudioNotifier.computeEffectiveDuration (iOS VBR MP3 fix)', () {
    test('returns reported duration during normal playback', () {
      final result = GlobalAudioNotifier.computeEffectiveDuration(
        reportedDuration: const Duration(minutes: 5, seconds: 35),
        currentPosition: const Duration(minutes: 2, seconds: 10),
      );
      expect(result, const Duration(minutes: 5, seconds: 35));
    });

    test('expands dynamically when position exceeds iOS estimated duration', () {
      final result = GlobalAudioNotifier.computeEffectiveDuration(
        reportedDuration: const Duration(minutes: 4, seconds: 51),
        currentPosition: const Duration(minutes: 5, seconds: 12),
      );
      expect(result, const Duration(minutes: 5, seconds: 12));
    });

    test('uses learned true duration when greater than iOS estimate', () {
      final result = GlobalAudioNotifier.computeEffectiveDuration(
        reportedDuration: const Duration(minutes: 4, seconds: 51),
        currentPosition: Duration.zero,
        knownTrueDuration: const Duration(minutes: 5, seconds: 35),
      );
      expect(result, const Duration(minutes: 5, seconds: 35));
    });

    test('expands past learned true duration if position exceeds both', () {
      final result = GlobalAudioNotifier.computeEffectiveDuration(
        reportedDuration: const Duration(minutes: 4, seconds: 51),
        currentPosition: const Duration(minutes: 5, seconds: 38),
        knownTrueDuration: const Duration(minutes: 5, seconds: 35),
      );
      expect(result, const Duration(minutes: 5, seconds: 38));
    });
  });
}
