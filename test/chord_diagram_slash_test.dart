import 'package:flutter_test/flutter_test.dart';
import 'package:himnario_iump/features/hymns/domain/hymn.dart';
import 'package:himnario_iump/features/hymns/presentation/widgets/chord_diagram_dialog.dart';

void main() {
  const openPitches = [4, 9, 2, 7, 11, 4]; // E A D G B e

  void verifyGuitarVoicingMatchesChord({
    required GuitarPosition pos,
    required int expectedBassPc,
    required Set<int> allowedPcs,
    required String label,
  }) {
    final lowestIdx = pos.lowestSoundedStringIndex;
    expect(lowestIdx, isNotNull, reason: '$label must sound at least one string');
    final actualBassPc = (openPitches[lowestIdx!] + pos.frets[lowestIdx]) % 12;
    expect(
      actualBassPc,
      expectedBassPc,
      reason: '$label lowest sounded string must match bass pitch class',
    );

    for (int s = 0; s < 6; s++) {
      final f = pos.frets[s];
      if (f >= 0) {
        final pc = (openPitches[s] + f) % 12;
        expect(
          allowedPcs.contains(pc),
          isTrue,
          reason: '$label string $s fret $f produces invalid pitch class $pc',
        );
      }
    }
  }

  group('ChordParser comprehensive chords (Piano & Guitar)', () {
    test('FA#7/LA# renders true first inversion on Piano and LA# bass on Guitar', () {
      final info = ChordParser.parse('FA#7/LA#');

      expect(info.fullName, 'FA# Dominante 7ª con Bajo en LA#');
      expect(info.bassNoteName, 'LA#');
      expect(info.pianoBassKey, 10);
      expect(info.pianoKeys, [10, 13, 16, 18]);
      expect(info.notes, ['LA#', 'DO#', 'MI', 'FA#']);

      expect(info.guitarPositions.length, 2);
      for (final pos in info.guitarPositions) {
        verifyGuitarVoicingMatchesChord(
          pos: pos,
          expectedBassPc: 10,
          allowedPcs: const {6, 10, 1, 4},
          label: 'FA#7/LA#',
        );
      }
    });

    test('algorithmic solver handles arbitrary slash chords (DOm7/SIb, SOL7/SI, REm/FA)', () {
      final cm7Bb = ChordParser.parse('DOm7/SIb');
      expect(cm7Bb.pianoBassKey, 10);
      expect(cm7Bb.pianoKeys.first, 10);
      expect(cm7Bb.guitarPositions, isNotEmpty);
      verifyGuitarVoicingMatchesChord(
        pos: cm7Bb.guitarPositions.first,
        expectedBassPc: 10,
        allowedPcs: const {0, 3, 7, 10},
        label: 'DOm7/SIb',
      );

      final g7B = ChordParser.parse('SOL7/SI');
      expect(g7B.pianoBassKey, 11);
      expect(g7B.pianoKeys.first, 11);
      expect(g7B.guitarPositions, isNotEmpty);
      verifyGuitarVoicingMatchesChord(
        pos: g7B.guitarPositions.first,
        expectedBassPc: 11,
        allowedPcs: const {7, 11, 2, 5},
        label: 'SOL7/SI',
      );

      final dmF = ChordParser.parse('REm/FA');
      expect(dmF.pianoBassKey, 5);
      expect(dmF.pianoKeys, [5, 9, 14]);
      expect(dmF.guitarPositions, isNotEmpty);
      verifyGuitarVoicingMatchesChord(
        pos: dmF.guitarPositions.first,
        expectedBassPc: 5,
        allowedPcs: const {2, 5, 9},
        label: 'REm/FA',
      );
    });

    test('all extended, altered, diminished and suspended qualities parse & voice accurately', () {
      // dim7: must have bb7 (9), NOT b7 (10)
      final cDim7 = ChordParser.parse('DOdim7');
      expect(cDim7.fullName, 'DO Disminuido 7ª');
      expect(cDim7.pianoKeys, [0, 3, 6, 9]);
      verifyGuitarVoicingMatchesChord(
        pos: cDim7.guitarPositions.first,
        expectedBassPc: 0,
        allowedPcs: const {0, 3, 6, 9},
        label: 'DOdim7',
      );

      // maj9: major 7th (11) + 9th (14), NOT dominant 7th
      final cMaj9 = ChordParser.parse('DOmaj9');
      expect(cMaj9.fullName, 'DO Mayor 9ª (Maj9)');
      expect(cMaj9.pianoKeys, [0, 4, 7, 11, 14]);
      verifyGuitarVoicingMatchesChord(
        pos: cMaj9.guitarPositions.first,
        expectedBassPc: 0,
        allowedPcs: const {0, 4, 7, 11, 2},
        label: 'DOmaj9',
      );

      // m6: minor 3rd (3) + major 6th (9)
      final am6 = ChordParser.parse('LAm6');
      expect(am6.fullName, 'LA Menor 6ª (m6)');
      verifyGuitarVoicingMatchesChord(
        pos: am6.guitarPositions.first,
        expectedBassPc: 9,
        allowedPcs: const {9, 0, 4, 6},
        label: 'LAm6',
      );

      // 7sus4: 4th (5) + 5th (7) + b7 (10)
      final g7sus4 = ChordParser.parse('SOL7sus4');
      expect(g7sus4.fullName, 'SOL 7 Suspendido 4ª (7sus4)');
      verifyGuitarVoicingMatchesChord(
        pos: g7sus4.guitarPositions.first,
        expectedBassPc: 7,
        allowedPcs: const {7, 0, 2, 5},
        label: 'SOL7sus4',
      );

      // aug: major 3rd (4) + augmented 5th (8)
      final cAug = ChordParser.parse('DOaug');
      expect(cAug.fullName, 'DO Aumentado');
      expect(cAug.pianoKeys, [0, 4, 8]);
      verifyGuitarVoicingMatchesChord(
        pos: cAug.guitarPositions.first,
        expectedBassPc: 0,
        allowedPcs: const {0, 4, 8},
        label: 'DOaug',
      );

      // 7(b9): 0, 4, 7, 10, 13
      final e7b9 = ChordParser.parse('MI7(b9)');
      expect(e7b9.fullName, 'MI Dominante 7ª (b9)');
      verifyGuitarVoicingMatchesChord(
        pos: e7b9.guitarPositions.first,
        expectedBassPc: 4,
        allowedPcs: const {4, 8, 11, 2, 5},
        label: 'MI7(b9)',
      );

      // 7(#5): 0, 4, 8, 10
      final g7sharp5 = ChordParser.parse('SOL7(#5)');
      expect(g7sharp5.fullName, 'SOL Aumentado 7ª');
      verifyGuitarVoicingMatchesChord(
        pos: g7sharp5.guitarPositions.first,
        expectedBassPc: 7,
        allowedPcs: const {7, 11, 3, 5},
        label: 'SOL7(#5)',
      );

      // 6/9 should NOT be parsed as a slash chord with bass "9"
      final c69 = ChordParser.parse('DO6/9');
      expect(c69.bassNoteName, isNull);
      expect(c69.fullName, 'DO Sexta con Novena (6/9)');

      // Every single quality from the Chord Builder must produce valid piano & guitar data
      const allQualities = [
        '', 'm', '7', 'm7', 'maj7', 'sus4', 'sus2', '7sus4', 'add9',
        '9', 'm9', 'maj9', '6', 'm6', '11', 'm11', '13', '13sus',
        'dim', 'dim7', 'm7(b5)', 'aug', '7(b9)', '7(#5)', '5',
      ];
      for (final q in allQualities) {
        final parsed = ChordParser.parse('RE$q');
        expect(parsed.pianoKeys, isNotEmpty, reason: 'RE$q pianoKeys empty');
        expect(parsed.guitarPositions, isNotEmpty, reason: 'RE$q guitarPositions empty');
        for (final k in parsed.pianoKeys) {
          expect(k >= 0 && k <= 23, isTrue, reason: 'RE$q piano key $k out of 2-octave bounds');
        }
      }
    });

    test('Hymn.transposeChord properly transposes slash chords and all English roots', () {
      expect(Hymn.transposeChord('FA#7/LA#', 2), 'SOL#7/DO');
      expect(Hymn.transposeChord('RE/FA#', 2), 'MI/SOL#');
      expect(Hymn.transposeChord('D', 2), 'E');
      expect(Hymn.transposeChord('F', 2), 'G');
      expect(Hymn.transposeChord('G', 2), 'A');
      expect(Hymn.transposeChord('A', 2), 'B');
    });
  });
}
