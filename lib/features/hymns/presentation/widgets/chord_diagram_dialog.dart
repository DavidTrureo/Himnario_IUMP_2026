import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class ChordDiagramDialog extends StatefulWidget {
  final String chordName;

  const ChordDiagramDialog({super.key, required this.chordName});

  static void show(BuildContext context, String chordName) {
    showDialog(
      context: context,
      builder: (context) => ChordDiagramDialog(chordName: chordName),
    );
  }

  @override
  State<ChordDiagramDialog> createState() => _ChordDiagramDialogState();
}

class _ChordDiagramDialogState extends State<ChordDiagramDialog> {
  int _guitarPosIndex = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final chordData = ChordParser.parse(widget.chordName);
    final posCount = chordData.guitarPositions.length;
    if (_guitarPosIndex >= posCount) {
      _guitarPosIndex = 0;
    }
    final currentPos = chordData.guitarPositions[_guitarPosIndex];

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      elevation: 16,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 380),
        padding: const EdgeInsets.all(22.0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.05),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.1),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Encabezado del Acorde (Badge + Nombre Completo + Cerrar)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.amber[600]!,
                              Colors.amber[800]!,
                            ],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.amber.withValues(alpha: 0.3),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Text(
                          widget.chordName,
                          style: GoogleFonts.outfit(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: Colors.black,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          chordData.fullName,
                          style: GoogleFonts.nunito(
                            fontSize: 13.5,
                            height: 1.2,
                            color: isDark ? Colors.white70 : Colors.black87,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: isDark ? Colors.white60 : Colors.black54),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Divider(color: isDark ? Colors.white12 : Colors.black12, height: 1),
            const SizedBox(height: 16),

            // Selector Tab / Vistas (Guitarra & Piano)
            DefaultTabController(
              length: 2,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    height: 44,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: TabBar(
                      labelColor: Colors.black,
                      unselectedLabelColor: isDark ? Colors.white60 : Colors.black54,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicator: BoxDecoration(
                        color: Colors.amber[500],
                        borderRadius: BorderRadius.circular(10),
                      ),
                      dividerColor: Colors.transparent,
                      labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                      tabs: const [
                        Tab(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.music_note_rounded, size: 18),
                              SizedBox(width: 6),
                              Text('Guitarra'),
                            ],
                          ),
                        ),
                        Tab(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.piano_rounded, size: 18),
                              SizedBox(width: 6),
                              Text('Piano'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 248,
                    child: TabBarView(
                      children: [
                        // Vista Mástil Guitarra
                        Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (posCount > 1)
                                    IconButton(
                                      icon: const Icon(Icons.chevron_left_rounded),
                                      color: isDark ? Colors.white60 : Colors.black54,
                                      onPressed: () {
                                        setState(() {
                                          _guitarPosIndex = (_guitarPosIndex - 1 + posCount) % posCount;
                                        });
                                      },
                                    ),
                                  CustomPaint(
                                    size: const Size(200, 200),
                                    painter: GuitarFretboardPainter(
                                      frets: currentPos.frets,
                                      fingers: currentPos.fingers,
                                      baseFret: currentPos.baseFret,
                                      isDark: isDark,
                                      accentColor: Colors.amber[500]!,
                                      bassStringIndex: chordData.bassNoteName != null
                                          ? currentPos.lowestSoundedStringIndex
                                          : null,
                                    ),
                                  ),
                                  if (posCount > 1)
                                    IconButton(
                                      icon: const Icon(Icons.chevron_right_rounded),
                                      color: isDark ? Colors.white60 : Colors.black54,
                                      onPressed: () {
                                        setState(() {
                                          _guitarPosIndex = (_guitarPosIndex + 1) % posCount;
                                        });
                                      },
                                    ),
                                ],
                              ),
                              if (chordData.bassNoteName != null || posCount > 1) ...[
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (chordData.bassNoteName != null)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF14B8A6).withValues(alpha: isDark ? 0.18 : 0.12),
                                          borderRadius: BorderRadius.circular(14),
                                          border: Border.all(
                                            color: const Color(0xFF14B8A6).withValues(alpha: 0.45),
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Container(
                                              width: 8,
                                              height: 8,
                                              decoration: const BoxDecoration(
                                                color: Color(0xFF14B8A6),
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'Bajo: ${chordData.bassNoteName}',
                                              style: GoogleFonts.outfit(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.bold,
                                                color: const Color(0xFF2DD4BF),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    if (chordData.bassNoteName != null && posCount > 1)
                                      const SizedBox(width: 8),
                                    if (posCount > 1)
                                      Text(
                                        'Posición ${_guitarPosIndex + 1} de $posCount',
                                        style: GoogleFonts.outfit(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: isDark ? Colors.white54 : Colors.black54,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),

                        // Vista Teclado Piano (2 Octavas con inversión real y bajo destacado)
                        Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              CustomPaint(
                                size: const Size(320, 148),
                                painter: PianoKeyboardPainter(
                                  activeKeys: chordData.pianoKeys,
                                  bassKey: chordData.pianoBassKey,
                                  isDark: isDark,
                                  accentColor: Colors.amber[500]!,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  if (chordData.bassNoteName != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF14B8A6).withValues(alpha: isDark ? 0.18 : 0.12),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color: const Color(0xFF14B8A6).withValues(alpha: 0.45),
                                        ),
                                      ),
                                      child: Text(
                                        'Bajo: ${chordData.bassNoteName}',
                                        style: GoogleFonts.outfit(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                          color: const Color(0xFF2DD4BF),
                                        ),
                                      ),
                                    ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.withValues(alpha: isDark ? 0.12 : 0.08),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
                                    ),
                                    child: Text(
                                      'Notas: ${chordData.notes.join(' - ')}',
                                      style: GoogleFonts.outfit(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12.5,
                                        color: Colors.amber[600],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GuitarPosition {
  final List<int> frets;
  final List<int> fingers;
  final int baseFret;

  const GuitarPosition(this.frets, this.fingers, {this.baseFret = 1});

  int? get lowestSoundedStringIndex {
    for (int i = 0; i < frets.length; i++) {
      if (frets[i] >= 0) return i;
    }
    return null;
  }
}

class ChordInfoData {
  final String fullName;
  final List<String> notes;
  final List<GuitarPosition> guitarPositions;
  final List<int> pianoKeys;
  final int? pianoBassKey;
  final String? bassNoteName;

  const ChordInfoData(
    this.fullName,
    this.notes,
    this.guitarPositions,
    this.pianoKeys, {
    this.pianoBassKey,
    this.bassNoteName,
  });
}

class ChordParser {
  static const List<String> spanishScale = [
    'DO', 'DO#', 'RE', 'RE#', 'MI', 'FA', 'FA#', 'SOL', 'SOL#', 'LA', 'LA#', 'SI'
  ];

  static const Map<String, int> _noteIndexMap = {
    'DO#': 1, 'C#': 1, 'REB': 1, 'DB': 1,
    'DOB': 11, 'CB': 11,
    'DO': 0, 'C': 0,
    'RE#': 3, 'D#': 3, 'MIB': 3, 'EB': 3,
    'RE': 2, 'D': 2,
    'MI#': 5, 'E#': 5,
    'MI': 4, 'E': 4,
    'FA#': 6, 'F#': 6, 'SOLB': 6, 'GB': 6,
    'FAB': 4, 'FB': 4,
    'FA': 5, 'F': 5,
    'SOL#': 8, 'G#': 8, 'LAB': 8, 'AB': 8,
    'SOL': 7, 'G': 7,
    'LA#': 10, 'A#': 10, 'SIB': 10, 'BB': 10,
    'LA': 9, 'A': 9,
    'SI#': 0, 'B#': 0,
    'SI': 11, 'B': 11,
  };

  static int _getNoteIndex(String note) {
    final clean = note.trim().toUpperCase();
    if (_noteIndexMap.containsKey(clean)) {
      return _noteIndexMap[clean]!;
    }
    // Si contiene notas con sufijos (ej: D7, Dm, C#m7)
    for (final entry in _noteIndexMap.entries) {
      if (clean.startsWith(entry.key)) {
        return entry.value;
      }
    }
    return 0;
  }

  static String _getSpanishNoteName(int index) {
    return spanishScale[index % 12];
  }

  static ChordInfoData parse(String rawChord) {
    final clean = rawChord.trim().replaceAll(RegExp(r'\[|\]'), '');
    if (clean.isEmpty) {
      return const ChordInfoData('Do Mayor', ['DO', 'MI', 'SOL'], [GuitarPosition([-1, 3, 2, 0, 1, 0], [0, 3, 2, 0, 1, 0])], [0, 4, 7]);
    }

    // Separar bajo alternativo sin confundir acordes 6/9
    String mainChord = clean;
    String bassNote = '';
    final slashMatch = RegExp(r'/([A-Za-z][A-Za-z#b]*)$').firstMatch(clean);
    if (slashMatch != null) {
      mainChord = clean.substring(0, slashMatch.start).trim();
      bassNote = slashMatch.group(1)!.trim();
    }

    // Identificar tónica (Root)
    final rootMatch = RegExp(
      r'^(DO#|DOb|DO|RE#|REb|RE|MI#|MIb|MI|FA#|FAb|FA|SOL#|SOLb|SOL|LA#|LAb|LA|SI#|SIb|SI|C#|Cb|C|D#|Db|D|E#|Eb|E|F#|Fb|F|G#|Gb|G|A#|Ab|A|B#|Bb|B)',
      caseSensitive: false,
    ).firstMatch(mainChord);

    String rootStr = 'C';
    String suffix = '';
    if (rootMatch != null) {
      rootStr = rootMatch.group(1)!;
      suffix = mainChord.substring(rootMatch.end).trim();
    } else {
      rootStr = mainChord;
    }

    final rootIndex = _getNoteIndex(rootStr);
    final bassIndex = bassNote.isNotEmpty ? _getNoteIndex(bassNote) : -1;

    // Análisis armónico completo de sufijos y cualidades
    final lowerSuffix = suffix.toLowerCase().replaceAll(' ', '');
    final bool is69 = lowerSuffix.contains('6/9') || lowerSuffix.contains('69');
    final bool isHalfDim = lowerSuffix.contains('m7(b5)') ||
        lowerSuffix.contains('m7b5') ||
        lowerSuffix.contains('ø');
    final bool isDim7 = !isHalfDim &&
        (lowerSuffix.contains('dim7') || lowerSuffix.contains('°7'));
    final bool isDim = !isHalfDim &&
        (isDim7 || lowerSuffix.contains('dim') || lowerSuffix.contains('°'));
    final bool isAug = lowerSuffix.contains('aug') ||
        lowerSuffix.contains('#5') ||
        lowerSuffix.contains('+');
    final bool hasFlat5 =
        !isHalfDim && !isDim && lowerSuffix.contains('b5');
    final bool hasMaj7 = suffix.contains('M7') ||
        lowerSuffix.contains('maj7') ||
        lowerSuffix.contains('maj9') ||
        lowerSuffix.contains('maj11') ||
        lowerSuffix.contains('maj13') ||
        lowerSuffix.contains('Δ');
    final bool isMinor = !isHalfDim &&
        !isDim &&
        ((lowerSuffix.startsWith('m') && !lowerSuffix.startsWith('maj')) ||
            lowerSuffix.startsWith('min') ||
            lowerSuffix.startsWith('-'));
    final bool isSus2 = lowerSuffix.contains('sus2') || lowerSuffix == '2';
    final bool isSus4 =
        lowerSuffix.contains('sus4') ||
            (lowerSuffix.contains('sus') && !isSus2) ||
            lowerSuffix == '4';
    final bool is5 = lowerSuffix == '5';

    final bool hasFlat9 = lowerSuffix.contains('b9');
    final bool hasSharp9 = lowerSuffix.contains('#9');
    final bool hasAdd9 = lowerSuffix.contains('add9') || lowerSuffix.contains('add2');
    final bool hasAdd11 = lowerSuffix.contains('add11');
    final bool has13 = lowerSuffix.contains('13');
    final bool has11 = lowerSuffix.contains('11') && !hasAdd11;
    final bool has9 = !hasAdd9 && !hasFlat9 && !hasSharp9 && !is69 && lowerSuffix.contains('9');
    final bool has6 = is69 ||
        (!isDim7 &&
            !has13 &&
            RegExp(r'(^|[^0-9])6([^0-9]|$)').hasMatch(lowerSuffix));
    final bool hasDom7 = !hasMaj7 &&
        !isDim7 &&
        (lowerSuffix.contains('7') ||
            has9 ||
            has11 ||
            has13 ||
            hasFlat9 ||
            hasSharp9);

    final List<int> intervals = [0];

    if (is5) {
      intervals.add(7);
    } else if (isHalfDim) {
      intervals.addAll([3, 6, 10]);
    } else if (isDim7) {
      intervals.addAll([3, 6, 9]); // 1 - b3 - b5 - bb7 (9 semitonos)
    } else if (isDim) {
      intervals.addAll([3, 6]);
    } else {
      // Tercera o suspensión
      if (isSus4) {
        intervals.add(5);
      } else if (isSus2) {
        intervals.add(2);
      } else if (isMinor) {
        intervals.add(3);
      } else {
        intervals.add(4); // Mayor por defecto
      }

      // Quinta (justa, aumentada o disminuida)
      if (isAug) {
        intervals.add(8);
      } else if (hasFlat5) {
        intervals.add(6);
      } else {
        intervals.add(7);
      }

      // Sexta (m6 / 6 / 6/9)
      if (has6) {
        intervals.add(9);
      }

      // Séptima
      if (hasMaj7) {
        intervals.add(11);
      } else if (hasDom7) {
        intervals.add(10);
      }
    }

    // Extensiones y alteraciones (en 2ª octava real para el piano de 2 octavas)
    if (hasFlat9) {
      if (!intervals.contains(13)) intervals.add(13);
    }
    if (hasSharp9) {
      if (!intervals.contains(15)) intervals.add(15);
    }
    if (hasAdd9 || has9 || is69) {
      if (!intervals.contains(14) && !intervals.contains(2)) intervals.add(14);
    }
    if (hasAdd11 || has11) {
      if (!intervals.contains(17) && !intervals.contains(5)) intervals.add(17);
    }
    if (has13) {
      if (!intervals.contains(14) && !intervals.contains(2)) intervals.add(14);
      if (!intervals.contains(9)) intervals.add(9);
    }

    // Construir teclas reales en 2 octavas (0..23) respetando el orden ascendente y la inversión/bajo
    final Set<int> chordPitchClasses = intervals.map((i) => (rootIndex + i) % 12).toSet();
    final List<int> pianoKeys = [];
    int? pianoBassKey;
    String? bassNoteName;

    if (bassIndex != -1) {
      pianoBassKey = bassIndex;
      bassNoteName = _getSpanishNoteName(bassIndex);
      pianoKeys.add(bassIndex);
      for (final i in intervals) {
        final pc = (rootIndex + i) % 12;
        if (pc == bassIndex) continue; // Ya está como nota más grave (inversión)
        final key = pc > bassIndex ? pc : pc + 12;
        if (!pianoKeys.contains(key)) {
          pianoKeys.add(key);
        }
      }
      pianoKeys.sort();
    } else {
      for (final i in intervals) {
        int key = rootIndex + i;
        while (key > 23) {
          key -= 12;
        }
        if (!pianoKeys.contains(key)) {
          pianoKeys.add(key);
        }
      }
      pianoKeys.sort();
    }

    final List<String> notes = pianoKeys.map((idx) => _getSpanishNoteName(idx)).toList();
    final String fullName = _buildFullName(rootStr, suffix, bassNote);

    final guitarPositions = _getGuitarPositions(
      clean,
      rootStr,
      suffix,
      bassNote,
      rootIndex,
      bassIndex: bassIndex,
      chordPitchClasses: chordPitchClasses,
      intervals: intervals,
    );

    return ChordInfoData(
      fullName,
      notes,
      guitarPositions,
      pianoKeys,
      pianoBassKey: pianoBassKey,
      bassNoteName: bassNoteName,
    );
  }

  static String _buildFullName(String root, String suffix, String bass) {
    final rootSpan = _getSpanishNoteName(_getNoteIndex(root));
    final lower = suffix.toLowerCase().replaceAll(' ', '');

    String quality = 'Mayor';
    if (lower.isEmpty) {
      quality = 'Mayor';
    } else if (lower == '5') {
      quality = 'Quinta (Power Chord)';
    } else if (lower.contains('m7(b5)') || lower.contains('m7b5') || lower.contains('ø')) {
      quality = 'Menor 7 Semidisminuido';
    } else if (lower.contains('dim7') || lower.contains('°7')) {
      quality = 'Disminuido 7ª';
    } else if (lower.contains('dim') || lower.contains('°')) {
      quality = 'Disminuido';
    } else if (lower.contains('13sus')) {
      quality = '13 Suspendido (13sus)';
    } else if (lower.contains('7sus4') || lower.contains('7sus')) {
      quality = '7 Suspendido 4ª (7sus4)';
    } else if (lower.contains('9sus')) {
      quality = '9 Suspendido (9sus4)';
    } else if (lower.contains('maj9')) {
      quality = 'Mayor 9ª (Maj9)';
    } else if (lower.contains('maj7') || suffix.contains('M7') || lower.contains('Δ')) {
      quality = lower.startsWith('m') && !lower.startsWith('maj')
          ? 'Menor Mayor 7ª'
          : 'Mayor 7ª (Maj7)';
    } else if (lower.startsWith('m11')) {
      quality = 'Menor 11ª (m11)';
    } else if (lower.startsWith('m9')) {
      quality = 'Menor 9ª (m9)';
    } else if (lower.startsWith('m7')) {
      quality = 'Menor 7ª';
    } else if (lower.startsWith('m6')) {
      quality = 'Menor 6ª (m6)';
    } else if (lower.startsWith('madd9')) {
      quality = 'Menor con Novena';
    } else if (lower.startsWith('m') && !lower.startsWith('maj')) {
      quality = 'Menor';
    } else if (lower.contains('6/9') || lower.contains('69')) {
      quality = 'Sexta con Novena (6/9)';
    } else if (lower.contains('add9') || lower.contains('add2')) {
      quality = 'con Novena (Add9)';
    } else if (lower.contains('add11')) {
      quality = 'con Onceava (Add11)';
    } else if (lower.contains('13')) {
      quality = 'Treceava (13)';
    } else if (lower.contains('11')) {
      quality = 'Onceava (11)';
    } else if (lower.contains('7(b9)') || lower.contains('7b9')) {
      quality = 'Dominante 7ª (b9)';
    } else if (lower.contains('7(#9)') || lower.contains('7#9')) {
      quality = 'Dominante 7ª (#9)';
    } else if (lower.contains('7(#5)') || lower.contains('7#5') || lower.contains('aug7') || lower.contains('7+')) {
      quality = 'Aumentado 7ª';
    } else if (lower.contains('7(b5)') || lower.contains('7b5')) {
      quality = 'Dominante 7ª (b5)';
    } else if (lower.contains('9')) {
      quality = 'Novena (9)';
    } else if (lower.contains('7')) {
      quality = 'Dominante 7ª';
    } else if (lower.contains('6')) {
      quality = 'Sexta (6)';
    } else if (lower.contains('sus2') || lower == '2') {
      quality = 'Suspendido 2ª (Sus2)';
    } else if (lower.contains('sus4') || lower.contains('sus') || lower == '4') {
      quality = 'Suspendido 4ª (Sus4)';
    } else if (lower.contains('aug') || lower.contains('+')) {
      quality = 'Aumentado';
    }

    if (bass.isNotEmpty) {
      final bassSpan = _getSpanishNoteName(_getNoteIndex(bass));
      return '$rootSpan $quality con Bajo en $bassSpan';
    }

    return '$rootSpan $quality';
  }

  static List<GuitarPosition> _getGuitarPositions(
    String fullChord,
    String root,
    String suffix,
    String bass,
    int rootIndex, {
    int bassIndex = -1,
    Set<int> chordPitchClasses = const {},
    List<int> intervals = const [],
  }) {
    final clean = fullChord.trim().toUpperCase();

    // Diccionario de acordes con bajo alternativo (Slash Chords) de uso frecuente en adoración
    final Map<String, List<GuitarPosition>> slashDictionary = {
      'FA#7/LA#': const [
        GuitarPosition([-1, 1, 4, 3, 2, 0], [0, 1, 4, 3, 2, 0], baseFret: 1),
        GuitarPosition([6, -1, 4, 6, 5, -1], [3, 0, 1, 4, 2, 0], baseFret: 4),
      ],
      'F#7/A#': const [
        GuitarPosition([-1, 1, 4, 3, 2, 0], [0, 1, 4, 3, 2, 0], baseFret: 1),
        GuitarPosition([6, -1, 4, 6, 5, -1], [3, 0, 1, 4, 2, 0], baseFret: 4),
      ],
      'FA#7/SIB': const [
        GuitarPosition([-1, 1, 4, 3, 2, 0], [0, 1, 4, 3, 2, 0], baseFret: 1),
        GuitarPosition([6, -1, 4, 6, 5, -1], [3, 0, 1, 4, 2, 0], baseFret: 4),
      ],
      'F#7/BB': const [
        GuitarPosition([-1, 1, 4, 3, 2, 0], [0, 1, 4, 3, 2, 0], baseFret: 1),
        GuitarPosition([6, -1, 4, 6, 5, -1], [3, 0, 1, 4, 2, 0], baseFret: 4),
      ],
      'FA#/LA#': const [
        GuitarPosition([-1, 1, 4, 3, 2, -1], [0, 1, 4, 3, 2, 0], baseFret: 1),
        GuitarPosition([6, -1, 4, 6, 7, -1], [2, 0, 1, 3, 4, 0], baseFret: 4),
      ],
      'F#/A#': const [
        GuitarPosition([-1, 1, 4, 3, 2, -1], [0, 1, 4, 3, 2, 0], baseFret: 1),
        GuitarPosition([6, -1, 4, 6, 7, -1], [2, 0, 1, 3, 4, 0], baseFret: 4),
      ],
      'RE7/FA#': const [
        GuitarPosition([2, 0, 0, 2, 1, 2], [2, 0, 0, 3, 1, 4], baseFret: 1),
      ],
      'D7/F#': const [
        GuitarPosition([2, 0, 0, 2, 1, 2], [2, 0, 0, 3, 1, 4], baseFret: 1),
      ],
      'SOL/FA#': const [
        GuitarPosition([2, 2, 0, 0, 0, 3], [1, 2, 0, 0, 0, 4], baseFret: 1),
      ],
      'G/F#': const [
        GuitarPosition([2, 2, 0, 0, 0, 3], [1, 2, 0, 0, 0, 4], baseFret: 1),
      ],
      'DO/SI': const [
        GuitarPosition([-1, 2, 2, 0, 1, 0], [0, 2, 3, 0, 1, 0], baseFret: 1),
      ],
      'C/B': const [
        GuitarPosition([-1, 2, 2, 0, 1, 0], [0, 2, 3, 0, 1, 0], baseFret: 1),
      ],
      'LA/DO#': const [
        GuitarPosition([-1, 4, 2, 2, 2, 0], [0, 4, 1, 1, 1, 0], baseFret: 1),
      ],
      'A/C#': const [
        GuitarPosition([-1, 4, 2, 2, 2, 0], [0, 4, 1, 1, 1, 0], baseFret: 1),
      ],
      'LA7/DO#': const [
        GuitarPosition([-1, 4, 2, 2, 2, 3], [0, 4, 1, 1, 1, 2], baseFret: 1),
      ],
      'A7/C#': const [
        GuitarPosition([-1, 4, 2, 2, 2, 3], [0, 4, 1, 1, 1, 2], baseFret: 1),
      ],
      'MI/SOL#': const [
        GuitarPosition([4, 2, 2, 1, 0, 0], [4, 2, 3, 1, 0, 0], baseFret: 1),
      ],
      'E/G#': const [
        GuitarPosition([4, 2, 2, 1, 0, 0], [4, 2, 3, 1, 0, 0], baseFret: 1),
      ],
      'MI7/SOL#': const [
        GuitarPosition([4, 2, 0, 1, 0, 0], [4, 2, 0, 1, 0, 0], baseFret: 1),
      ],
      'E7/G#': const [
        GuitarPosition([4, 2, 0, 1, 0, 0], [4, 2, 0, 1, 0, 0], baseFret: 1),
      ],
      'FA/LA': const [
        GuitarPosition([-1, 0, 3, 2, 1, 1], [0, 0, 3, 2, 1, 1], baseFret: 1),
      ],
      'F/A': const [
        GuitarPosition([-1, 0, 3, 2, 1, 1], [0, 0, 3, 2, 1, 1], baseFret: 1),
      ],
      'SI7/RE#': const [
        GuitarPosition([-1, -1, 1, 2, 0, 2], [0, 0, 1, 2, 0, 3], baseFret: 1),
      ],
      'B7/D#': const [
        GuitarPosition([-1, -1, 1, 2, 0, 2], [0, 0, 1, 2, 0, 3], baseFret: 1),
      ],
    };

    if (slashDictionary.containsKey(clean)) {
      return slashDictionary[clean]!;
    }

    // Diccionario de acordes comunes y compuestos específicos
    final Map<String, GuitarPosition> dictionary = {
      // DO / C
      'C': const GuitarPosition([-1, 3, 2, 0, 1, 0], [0, 3, 2, 0, 1, 0]),
      'DO': const GuitarPosition([-1, 3, 2, 0, 1, 0], [0, 3, 2, 0, 1, 0]),
      'CM': const GuitarPosition([-1, 3, 5, 5, 4, 3], [0, 1, 3, 4, 2, 1], baseFret: 3),
      'DOM': const GuitarPosition([-1, 3, 5, 5, 4, 3], [0, 1, 3, 4, 2, 1], baseFret: 3),
      'CADD9': const GuitarPosition([-1, 3, 2, 0, 3, 0], [0, 2, 1, 0, 3, 0]),
      'DOADD9': const GuitarPosition([-1, 3, 2, 0, 3, 0], [0, 2, 1, 0, 3, 0]),
      'CSUS4': const GuitarPosition([-1, 3, 3, 0, 1, 1], [0, 3, 4, 0, 1, 1]),
      'DOSUS4': const GuitarPosition([-1, 3, 3, 0, 1, 1], [0, 3, 4, 0, 1, 1]),
      'CSUS2': const GuitarPosition([-1, 3, 0, 0, 1, 0], [0, 3, 0, 0, 1, 0]),
      'DOSUS2': const GuitarPosition([-1, 3, 0, 0, 1, 0], [0, 3, 0, 0, 1, 0]),
      'C7': const GuitarPosition([-1, 3, 2, 3, 1, 0], [0, 3, 2, 4, 1, 0]),
      'DO7': const GuitarPosition([-1, 3, 2, 3, 1, 0], [0, 3, 2, 4, 1, 0]),
      'CMAJ7': const GuitarPosition([-1, 3, 2, 0, 0, 0], [0, 3, 2, 0, 0, 0]),
      'DOMAJ7': const GuitarPosition([-1, 3, 2, 0, 0, 0], [0, 3, 2, 0, 0, 0]),
      'C/E': const GuitarPosition([0, 3, 2, 0, 1, 0], [0, 3, 2, 0, 1, 0]),
      'DO/MI': const GuitarPosition([0, 3, 2, 0, 1, 0], [0, 3, 2, 0, 1, 0]),
      'C/G': const GuitarPosition([3, 3, 2, 0, 1, 0], [3, 4, 2, 0, 1, 0]),
      'DO/SOL': const GuitarPosition([3, 3, 2, 0, 1, 0], [3, 4, 2, 0, 1, 0]),

      // RE / D
      'D': const GuitarPosition([-1, -1, 0, 2, 3, 2], [0, 0, 0, 1, 3, 2]),
      'RE': const GuitarPosition([-1, -1, 0, 2, 3, 2], [0, 0, 0, 1, 3, 2]),
      'DM': const GuitarPosition([-1, -1, 0, 2, 3, 1], [0, 0, 0, 2, 3, 1]),
      'REM': const GuitarPosition([-1, -1, 0, 2, 3, 1], [0, 0, 0, 2, 3, 1]),
      'DADD9': const GuitarPosition([-1, -1, 0, 2, 3, 0], [0, 0, 0, 1, 2, 0]),
      'READD9': const GuitarPosition([-1, -1, 0, 2, 3, 0], [0, 0, 0, 1, 2, 0]),
      'DSUS4': const GuitarPosition([-1, -1, 0, 2, 3, 3], [0, 0, 0, 1, 2, 3]),
      'RESUS4': const GuitarPosition([-1, -1, 0, 2, 3, 3], [0, 0, 0, 1, 2, 3]),
      'DSUS2': const GuitarPosition([-1, -1, 0, 2, 3, 0], [0, 0, 0, 1, 2, 0]),
      'RESUS2': const GuitarPosition([-1, -1, 0, 2, 3, 0], [0, 0, 0, 1, 2, 0]),
      'D7': const GuitarPosition([-1, -1, 0, 2, 1, 2], [0, 0, 0, 2, 1, 3]),
      'RE7': const GuitarPosition([-1, -1, 0, 2, 1, 2], [0, 0, 0, 2, 1, 3]),
      'D/F#': const GuitarPosition([2, 0, 0, 2, 3, 2], [1, 0, 0, 2, 4, 3]),
      'RE/FA#': const GuitarPosition([2, 0, 0, 2, 3, 2], [1, 0, 0, 2, 4, 3]),

      // MI / E
      'E': const GuitarPosition([0, 2, 2, 1, 0, 0], [0, 2, 3, 1, 0, 0]),
      'MI': const GuitarPosition([0, 2, 2, 1, 0, 0], [0, 2, 3, 1, 0, 0]),
      'EM': const GuitarPosition([0, 2, 2, 0, 0, 0], [0, 2, 3, 0, 0, 0]),
      'MIM': const GuitarPosition([0, 2, 2, 0, 0, 0], [0, 2, 3, 0, 0, 0]),
      'E7': const GuitarPosition([0, 2, 0, 1, 0, 0], [0, 2, 0, 1, 0, 0]),
      'MI7': const GuitarPosition([0, 2, 0, 1, 0, 0], [0, 2, 0, 1, 0, 0]),
      'ESUS4': const GuitarPosition([0, 2, 2, 2, 0, 0], [0, 1, 2, 3, 0, 0]),
      'MISUS4': const GuitarPosition([0, 2, 2, 2, 0, 0], [0, 1, 2, 3, 0, 0]),

      // FA / F
      'F': const GuitarPosition([1, 3, 3, 2, 1, 1], [1, 3, 4, 2, 1, 1]),
      'FA': const GuitarPosition([1, 3, 3, 2, 1, 1], [1, 3, 4, 2, 1, 1]),
      'FM': const GuitarPosition([1, 3, 3, 1, 1, 1], [1, 3, 4, 1, 1, 1]),
      'FAM': const GuitarPosition([1, 3, 3, 1, 1, 1], [1, 3, 4, 1, 1, 1]),
      'F#M': const GuitarPosition([2, 4, 4, 2, 2, 2], [1, 3, 4, 1, 1, 1]),
      'FA#M': const GuitarPosition([2, 4, 4, 2, 2, 2], [1, 3, 4, 1, 1, 1]),

      // SOL / G
      'G': const GuitarPosition([3, 2, 0, 0, 0, 3], [2, 1, 0, 0, 0, 3]),
      'SOL': const GuitarPosition([3, 2, 0, 0, 0, 3], [2, 1, 0, 0, 0, 3]),
      'GM': const GuitarPosition([3, 5, 5, 3, 3, 3], [1, 3, 4, 1, 1, 1], baseFret: 3),
      'SOLM': const GuitarPosition([3, 5, 5, 3, 3, 3], [1, 3, 4, 1, 1, 1], baseFret: 3),
      'G7': const GuitarPosition([3, 2, 0, 0, 0, 1], [3, 2, 0, 0, 0, 1]),
      'SOL7': const GuitarPosition([3, 2, 0, 0, 0, 1], [3, 2, 0, 0, 0, 1]),
      'GSUS4': const GuitarPosition([3, 3, 0, 0, 1, 3], [2, 3, 0, 0, 1, 4]),
      'SOLSUS4': const GuitarPosition([3, 3, 0, 0, 1, 3], [2, 3, 0, 0, 1, 4]),
      'G/B': const GuitarPosition([-1, 2, 0, 0, 0, 3], [0, 1, 0, 0, 0, 2]),
      'SOL/SI': const GuitarPosition([-1, 2, 0, 0, 0, 3], [0, 1, 0, 0, 0, 2]),

      // LA / A
      'A': const GuitarPosition([-1, 0, 2, 2, 2, 0], [0, 0, 1, 2, 3, 0]),
      'LA': const GuitarPosition([-1, 0, 2, 2, 2, 0], [0, 0, 1, 2, 3, 0]),
      'AM': const GuitarPosition([-1, 0, 2, 2, 1, 0], [0, 0, 2, 3, 1, 0]),
      'LAM': const GuitarPosition([-1, 0, 2, 2, 1, 0], [0, 0, 2, 3, 1, 0]),
      'A7': const GuitarPosition([-1, 0, 2, 0, 2, 0], [0, 0, 1, 0, 2, 0]),
      'LA7': const GuitarPosition([-1, 0, 2, 0, 2, 0], [0, 0, 1, 0, 2, 0]),
      'AM7': const GuitarPosition([-1, 0, 2, 0, 1, 0], [0, 0, 2, 0, 1, 0]),
      'LAM7': const GuitarPosition([-1, 0, 2, 0, 1, 0], [0, 0, 2, 0, 1, 0]),
      'AADD9': const GuitarPosition([-1, 0, 2, 2, 0, 0], [0, 0, 1, 2, 0, 0]),
      'LAADD9': const GuitarPosition([-1, 0, 2, 2, 0, 0], [0, 0, 1, 2, 0, 0]),
      'AM/G': const GuitarPosition([3, 0, 2, 2, 1, 0], [3, 0, 2, 4, 1, 0]),
      'LAM/SOL': const GuitarPosition([3, 0, 2, 2, 1, 0], [3, 0, 2, 4, 1, 0]),

      // SI / B
      'B': const GuitarPosition([-1, 2, 4, 4, 4, 2], [0, 1, 2, 3, 4, 1], baseFret: 2),
      'SI': const GuitarPosition([-1, 2, 4, 4, 4, 2], [0, 1, 2, 3, 4, 1], baseFret: 2),
      'BM': const GuitarPosition([-1, 2, 4, 4, 3, 2], [0, 1, 3, 4, 2, 1], baseFret: 2),
      'SIM': const GuitarPosition([-1, 2, 4, 4, 3, 2], [0, 1, 3, 4, 2, 1], baseFret: 2),
      'B7': const GuitarPosition([-1, 2, 1, 2, 0, 2], [0, 2, 1, 3, 0, 4]),
      'SI7': const GuitarPosition([-1, 2, 1, 2, 0, 2], [0, 2, 1, 3, 0, 4]),
      // Acordes Semidisminuidos (m7b5) y Disminuidos (dim)
      'CM7(B5)': const GuitarPosition([-1, 3, 4, 3, 4, -1], [0, 1, 3, 2, 4, 0]),
      'DOM7(B5)': const GuitarPosition([-1, 3, 4, 3, 4, -1], [0, 1, 3, 2, 4, 0]),
      'CM7B5': const GuitarPosition([-1, 3, 4, 3, 4, -1], [0, 1, 3, 2, 4, 0]),
      'DOM7B5': const GuitarPosition([-1, 3, 4, 3, 4, -1], [0, 1, 3, 2, 4, 0]),
      'CDIM': const GuitarPosition([-1, 3, 4, 2, 4, -1], [0, 2, 3, 1, 4, 0]),
      'DODIM': const GuitarPosition([-1, 3, 4, 2, 4, -1], [0, 2, 3, 1, 4, 0]),

      'C#M7(B5)': const GuitarPosition([-1, 4, 5, 4, 5, -1], [0, 1, 3, 2, 4, 0]),
      'DO#M7(B5)': const GuitarPosition([-1, 4, 5, 4, 5, -1], [0, 1, 3, 2, 4, 0]),

      'DM7(B5)': const GuitarPosition([-1, 5, 6, 5, 6, -1], [0, 1, 3, 2, 4, 0]),
      'REM7(B5)': const GuitarPosition([-1, 5, 6, 5, 6, -1], [0, 1, 3, 2, 4, 0]),

      'EM7(B5)': const GuitarPosition([0, 1, 0, 0, 0, 0], [0, 1, 0, 0, 0, 0]),
      'MIM7(B5)': const GuitarPosition([0, 1, 0, 0, 0, 0], [0, 1, 0, 0, 0, 0]),

      'F#M7(B5)': const GuitarPosition([2, -1, 2, 2, 1, -1], [2, 0, 3, 4, 1, 0]),
      'FA#M7(B5)': const GuitarPosition([2, -1, 2, 2, 1, -1], [2, 0, 3, 4, 1, 0]),

      'GM7(B5)': const GuitarPosition([3, -1, 3, 3, 2, -1], [2, 0, 3, 4, 1, 0]),
      'SOLM7(B5)': const GuitarPosition([3, -1, 3, 3, 2, -1], [2, 0, 3, 4, 1, 0]),

      'AM7(B5)': const GuitarPosition([-1, 0, 1, 0, 1, 0], [0, 0, 1, 0, 2, 0]),
      'LAM7(B5)': const GuitarPosition([-1, 0, 1, 0, 1, 0], [0, 0, 1, 0, 2, 0]),

      'BM7(B5)': const GuitarPosition([-1, 2, 3, 2, 3, -1], [0, 1, 3, 2, 4, 0]),
      'SIM7(B5)': const GuitarPosition([-1, 2, 3, 2, 3, -1], [0, 1, 3, 2, 4, 0]),
    };

    if (dictionary.containsKey(clean)) {
      final exact = dictionary[clean]!;
      // For exact dictionary matches, we only provide 1 position for now.
      return [exact];
    }

    // Si es un acorde con bajo alternativo (Slash Chord) no listado arriba,
    // resolver posiciones reales de guitarra garantizando que la nota más grave sea `bassIndex`.
    final lower = suffix.toLowerCase().replaceAll(' ', '');
    final bool isSimpleClassicBarre = bassIndex == -1 &&
        (lower.isEmpty ||
            lower == 'm' ||
            lower == '7' ||
            lower == 'm7' ||
            lower == 'maj7' ||
            lower == 'sus4');

    if (!isSimpleClassicBarre && chordPitchClasses.isNotEmpty) {
      final int targetBass = bassIndex != -1 ? bassIndex : rootIndex;
      final solved = _solveGuitarPositions(
        rootIndex: rootIndex,
        bassIndex: targetBass,
        chordPitchClasses: chordPitchClasses,
        intervals: intervals,
      );
      if (solved.isNotEmpty) {
        return solved;
      }
    }

    // Plantillas CAGED clásicas (Cejuela en 5ª y 6ª cuerda) para acordes básicos sin bajo alternativo
    final bool hasMaj7 = lower == 'maj7';
    final bool has7 = lower == '7' || lower == 'm7';
    final bool isSus4 = lower == 'sus4';
    final bool isMinor = lower == 'm' || lower == 'm7';

    // Configuración Base - Cuerda 5 (A shape)
    List<int> aFrets = [-1, 1, 3, 3, 3, 1]; // Mayor
    List<int> aFingers = [0, 1, 2, 3, 4, 1];

    // Configuración Base - Cuerda 6 (E shape)
    List<int> eFrets = [1, 3, 3, 2, 1, 1]; // Mayor
    List<int> eFingers = [1, 3, 4, 2, 1, 1];

    if (isSus4) {
      aFrets = [-1, 1, 3, 3, 4, 1];
      aFingers = [0, 1, 2, 3, 4, 1];
      eFrets = [1, 3, 3, 3, 1, 1];
      eFingers = [1, 2, 3, 4, 1, 1];
    } else if (hasMaj7) {
      aFrets = [-1, 1, 3, 2, 3, 1];
      aFingers = [0, 1, 3, 2, 4, 1];
      eFrets = [1, -1, 2, 2, 1, -1];
      eFingers = [1, 0, 3, 4, 2, 0];
    } else if (isMinor && has7) { // m7
      aFrets = [-1, 1, 3, 1, 2, 1];
      aFingers = [0, 1, 3, 1, 2, 1];
      eFrets = [1, 3, 1, 1, 1, 1];
      eFingers = [1, 3, 1, 1, 1, 1];
    } else if (has7) { // Dominant 7
      aFrets = [-1, 1, 3, 1, 3, 1];
      aFingers = [0, 1, 3, 1, 4, 1];
      eFrets = [1, 3, 1, 2, 1, 1];
      eFingers = [1, 3, 1, 2, 1, 1];
    } else if (isMinor) { // Minor triad
      aFrets = [-1, 1, 3, 3, 2, 1];
      aFingers = [0, 1, 3, 4, 2, 1];
      eFrets = [1, 3, 3, 1, 1, 1];
      eFingers = [1, 3, 4, 1, 1, 1];
    }

    GuitarPosition generatePos(List<int> patternFrets, List<int> patternFingers, int offset) {
      final int fretOffset = (rootIndex + offset) % 12;
      final int finalBaseFret = fretOffset == 0 ? 12 : fretOffset;
      final int shift = finalBaseFret - 1;
      final absoluteFrets = patternFrets.map((f) => (f == -1 || f == 0) ? f : f + shift).toList();
      return GuitarPosition(absoluteFrets, patternFingers, baseFret: finalBaseFret);
    }

    final posA = generatePos(aFrets, aFingers, 3); // A string (Offset 3)
    final posE = generatePos(eFrets, eFingers, 8); // E string (Offset 8)

    // Ordenar de forma inteligente: el que está más cerca del clavijero se muestra primero
    if (posE.baseFret < posA.baseFret) {
      return [posE, posA];
    } else {
      return [posA, posE];
    }
  }

  /// Solucionador armónico universal para guitarra (acordes compuestos, extendidos, alterados y Slash Chords).
  /// Garantiza que la cuerda más grave que suena sea exactamente `bassIndex` y que el resto
  /// de las cuerdas formen una digitación cómoda y real (<= 3 trastes de apertura, <= 4 dedos).
  static List<GuitarPosition> _solveGuitarPositions({
    required int rootIndex,
    required int bassIndex,
    required Set<int> chordPitchClasses,
    required List<int> intervals,
  }) {
    // Notas características que definen el color del acorde (excluye la 5ª justa como obligatoria en acordes de 5+ notas)
    final Set<int> strictEssential = {rootIndex, bassIndex};
    for (final interval in intervals) {
      final mod = interval % 12;
      if (mod == 0) continue;
      // En acordes de 4+ notas, la 5ª justa (7) es opcional para caber en 4 dedos;
      // pero la 5ª alterada (6 u 8), 3ª/sus, 6ª, 7ª y extensiones (9, 11, 13) sí son características.
      if (mod == 7 && intervals.length >= 4) continue;
      strictEssential.add((rootIndex + interval) % 12);
    }

    final strictResults = _runGuitarVoicingSearch(
      bassIndex: bassIndex,
      chordPitchClasses: chordPitchClasses,
      essential: strictEssential,
    );
    if (strictResults.isNotEmpty) return strictResults;

    // Respaldo suave para acordes muy densos (ej. 13sus con bajo externo):
    // prioriza bajo + tónica + 3ª/sus + la tensión principal (séptima o extensión más alta)
    final Set<int> relaxedEssential = {rootIndex, bassIndex};
    if (intervals.length > 1) {
      relaxedEssential.add((rootIndex + intervals[1]) % 12);
    }
    if (intervals.length > 2) {
      relaxedEssential.add((rootIndex + intervals.last) % 12);
    }
    return _runGuitarVoicingSearch(
      bassIndex: bassIndex,
      chordPitchClasses: chordPitchClasses,
      essential: relaxedEssential,
    );
  }

  static List<GuitarPosition> _runGuitarVoicingSearch({
    required int bassIndex,
    required Set<int> chordPitchClasses,
    required Set<int> essential,
  }) {
    const List<int> openPitches = [4, 9, 2, 7, 11, 4]; // E A D G B e
    final Set<int> allowed = {...chordPitchClasses, bassIndex};

    final List<({int score, int bassString, GuitarPosition pos})> candidates = [];

    for (final bassString in [0, 1, 2]) {
      final int bassFret = (bassIndex - openPitches[bassString] + 12) % 12;
      if (bassFret > 9) continue;

      final int minWinStart = bassFret == 0 ? 1 : (bassFret - 3).clamp(1, 9);
      final int maxWinStart = bassFret == 0 ? 1 : bassFret.clamp(1, 9);

      for (int winStart = minWinStart; winStart <= maxWinStart; winStart++) {
        final List<List<int>> optionsPerString = List.generate(6, (s) {
          if (s < bassString) return const [-1];
          if (s == bassString) return [bassFret];
          final List<int> opts = [-1];
          if (winStart == 1 && allowed.contains(openPitches[s])) {
            opts.add(0);
          }
          for (int f = winStart; f <= winStart + 3; f++) {
            if (allowed.contains((openPitches[s] + f) % 12)) {
              opts.add(f);
            }
          }
          return opts;
        });

        final List<int> current = List.filled(6, -1);

        void search(int s) {
          if (s == 6) {
            int sounded = 0;
            int frettedCount = 0;
            int minFret = 99;
            int maxFret = 0;
            final Set<int> covered = {};
            int internalMutes = 0;
            int lastSounded = -1;

            for (int i = 0; i < 6; i++) {
              final f = current[i];
              if (f >= 0) {
                sounded++;
                covered.add((openPitches[i] + f) % 12);
                if (lastSounded != -1 && i - lastSounded > 1) {
                  internalMutes += (i - lastSounded - 1);
                }
                lastSounded = i;
                if (f > 0) {
                  frettedCount++;
                  if (f < minFret) minFret = f;
                  if (f > maxFret) maxFret = f;
                }
              }
            }

            final minSounded = essential.length >= 4 ? 4 : 3;
            if (sounded < minSounded) return;
            if (!covered.containsAll(essential)) return;
            if (internalMutes > 1) return;

            final span = frettedCount > 0 ? (maxFret - minFret) : 0;
            if (span > 3) return;

            // Validar dedos disponibles (máx 4 dedos, o cejilla en minFret)
            bool usesBarre = false;
            if (frettedCount > 4) {
              final atMin = current.where((f) => f == minFret).length;
              final aboveMin = frettedCount - atMin;
              if (aboveMin > 3) return;
              usesBarre = true;
            }

            // Asignar dedos lógicos 1..4
            final List<int> fingers = List.filled(6, 0);
            int nextFinger = usesBarre ? 2 : 1;
            for (int fVal = minFret; fVal <= maxFret; fVal++) {
              for (int i = 0; i < 6; i++) {
                if (current[i] == fVal) {
                  if (usesBarre && fVal == minFret) {
                    fingers[i] = 1;
                  } else {
                    fingers[i] = nextFinger.clamp(1, 4);
                    nextFinger++;
                  }
                }
              }
            }

            final int baseFret =
                (frettedCount == 0 || maxFret <= 4) ? 1 : minFret;

            // Calcular puntuación musical y ergonómica
            int score = 0;
            if (covered.containsAll(chordPitchClasses)) score += 30;
            score += sounded * 8;
            if (internalMutes == 0) score += 22;
            score -= internalMutes * 14;
            score -= baseFret * 4;
            score -= span * 4;
            if (usesBarre) score -= 8;
            if (bassString == 0 || bassString == 1) score += 6;

            candidates.add((
              score: score,
              bassString: bassString,
              pos: GuitarPosition(
                List<int>.from(current),
                fingers,
                baseFret: baseFret,
              ),
            ));
            return;
          }

          for (final f in optionsPerString[s]) {
            current[s] = f;
            search(s + 1);
          }
        }

        search(0);
      }
    }

    if (candidates.isEmpty) return const [];

    candidates.sort((a, b) => b.score.compareTo(a.score));

    final List<GuitarPosition> results = [];
    final Set<String> seenKeys = {};
    final Set<int> usedBassStrings = {};

    // Primera pasada: mejor posición por cada cuerda de bajo distinta (hasta 2)
    for (final c in candidates) {
      final key = c.pos.frets.join(',');
      if (seenKeys.contains(key)) continue;
      if (!usedBassStrings.contains(c.bassString)) {
        seenKeys.add(key);
        usedBassStrings.add(c.bassString);
        results.add(c.pos);
        if (results.length >= 2) break;
      }
    }

    // Si solo hubo 1 cuerda de bajo válida, ofrecer una 2ª alternativa si existe
    if (results.length < 2) {
      for (final c in candidates) {
        final key = c.pos.frets.join(',');
        if (!seenKeys.contains(key)) {
          seenKeys.add(key);
          results.add(c.pos);
          if (results.length >= 2) break;
        }
      }
    }

    return results;
  }
}



class GuitarFretboardPainter extends CustomPainter {
  final List<int> frets;
  final List<int> fingers;
  final int baseFret;
  final bool isDark;
  final Color accentColor;
  final int? bassStringIndex;

  static const Color _bassColor = Color(0xFF14B8A6);

  GuitarFretboardPainter({
    required this.frets,
    required this.fingers,
    required this.baseFret,
    required this.isDark,
    required this.accentColor,
    this.bassStringIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const int stringsCount = 6;
    const int fretsCount = 5;

    final double topMargin = 30.0;
    final double stringSpacing = size.width / (stringsCount - 1);
    final double fretSpacing = (size.height - topMargin) / fretsCount;

    // Fondo Mástil Madera Oscura Elegante
    final woodRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(-8, topMargin - 4, size.width + 16, size.height - topMargin + 8),
      const Radius.circular(10),
    );
    final woodPaint = Paint()
      ..color = isDark ? const Color(0xFF1E293B) : const Color(0xFF334155);
    canvas.drawRRect(woodRect, woodPaint);

    // Cejuela Superior Metálica / Marfil
    final nutPaint = Paint()
      ..color = baseFret == 1 ? (isDark ? Colors.amber[300]! : Colors.amber[400]!) : Colors.grey[400]!
      ..strokeWidth = 5.0;
    canvas.drawLine(Offset(0, topMargin), Offset(size.width, topMargin), nutPaint);

    // Trastes Plata
    final fretPaint = Paint()
      ..color = isDark ? Colors.white38 : Colors.white60
      ..strokeWidth = 1.5;

    for (int i = 1; i <= fretsCount; i++) {
      final y = topMargin + i * fretSpacing;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), fretPaint);
    }

    // Número de Traste Base (Cejuela desplazada)
    if (baseFret > 1) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: '$baseFretª',
          style: GoogleFonts.outfit(
            color: Colors.amber[400],
            fontWeight: FontWeight.bold,
            fontSize: 12,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      textPainter.paint(canvas, Offset(-24, topMargin + fretSpacing / 2 - 6));
    }

    // Cuerdas con grosor variable (Cuerda 6 E baja es gruesa, cuerda 1 E alta es delgada)
    for (int i = 0; i < stringsCount; i++) {
      final x = i * stringSpacing;
      final stringThickness = 2.4 - (i * 0.3); // De 2.4px a 0.9px
      final stringPaint = Paint()
        ..color = isDark ? Colors.white.withValues(alpha: 0.8) : Colors.white.withValues(alpha: 0.9)
        ..strokeWidth = stringThickness;

      canvas.drawLine(Offset(x, topMargin), Offset(x, size.height), stringPaint);

      final fret = frets[i];
      final bool isBassString = bassStringIndex != null && i == bassStringIndex;
      final textPainter = TextPainter(textDirection: TextDirection.ltr);

      if (fret == -1) {
        // Cuerda Silenciada (X roja)
        textPainter.text = TextSpan(
          text: 'X',
          style: GoogleFonts.outfit(color: Colors.redAccent[200], fontWeight: FontWeight.w900, fontSize: 13),
        );
        textPainter.layout();
        textPainter.paint(canvas, Offset(x - textPainter.width / 2, 6));
      } else if (fret == 0) {
        // Cuerda al aire (O verde o turquesa si es el bajo alternativo)
        textPainter.text = TextSpan(
          text: 'O',
          style: GoogleFonts.outfit(
            color: isBassString
                ? _bassColor
                : (Colors.greenAccent[400] ?? Colors.greenAccent),
            fontWeight: FontWeight.w900,
            fontSize: 13,
          ),
        );
        textPainter.layout();
        textPainter.paint(canvas, Offset(x - textPainter.width / 2, 6));
      } else {
        // Punto Neón sobre el traste (turquesa si es bajo alternativo, ámbar si es nota del acorde)
        final displayFret = (baseFret > 1) ? (fret - baseFret + 1) : fret;
        final cy = topMargin + (displayFret - 0.5) * fretSpacing;
        final dotColor = isBassString ? _bassColor : accentColor;

        final glowPaint = Paint()
          ..color = dotColor.withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
        canvas.drawCircle(Offset(x, cy), 12, glowPaint);

        final dotPaint = Paint()..color = dotColor;
        canvas.drawCircle(Offset(x, cy), 10, dotPaint);

        final fingerNum = fingers[i];
        if (fingerNum > 0) {
          textPainter.text = TextSpan(
            text: '$fingerNum',
            style: GoogleFonts.outfit(
              color: isBassString ? Colors.white : Colors.black,
              fontWeight: FontWeight.w900,
              fontSize: 11,
            ),
          );
          textPainter.layout();
          textPainter.paint(canvas, Offset(x - textPainter.width / 2, cy - textPainter.height / 2));
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class PianoKeyboardPainter extends CustomPainter {
  final List<int> activeKeys;
  final int? bassKey;
  final bool isDark;
  final Color accentColor;

  static const Color _bassColor = Color(0xFF14B8A6);

  PianoKeyboardPainter({
    required this.activeKeys,
    this.bassKey,
    required this.isDark,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 2 Octavas completas (14 teclas blancas, semitonos 0..23) para mostrar inversiones reales
    const int octaves = 2;
    const int whitePerOctave = 7;
    const int whiteKeyCount = octaves * whitePerOctave;
    final double keyWidth = size.width / whiteKeyCount;

    final whiteKeyPaint = Paint()
      ..color = isDark ? const Color(0xFFF8FAFC) : Colors.white
      ..style = PaintingStyle.fill;

    final whiteBorderPaint = Paint()
      ..color = isDark ? Colors.black45 : Colors.black26
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;

    final blackKeyPaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.fill;

    final activeKeyPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.fill;

    final bassKeyPaint = Paint()
      ..color = _bassColor
      ..style = PaintingStyle.fill;

    const List<int> whiteNoteOffsets = [0, 2, 4, 5, 7, 9, 11];

    // Dibujar Teclas Blancas (2 octavas: 0..23)
    for (int oct = 0; oct < octaves; oct++) {
      for (int i = 0; i < whitePerOctave; i++) {
        final int globalWhiteIdx = oct * whitePerOctave + i;
        final double x = globalWhiteIdx * keyWidth;
        final int noteVal = oct * 12 + whiteNoteOffsets[i];
        final bool isPressed = activeKeys.contains(noteVal);
        final bool isBass = bassKey != null && noteVal == bassKey;

        final rrect = RRect.fromRectAndRadius(
          Rect.fromLTWH(x + 0.6, 0, keyWidth - 1.2, size.height),
          const Radius.circular(4),
        );

        canvas.drawRRect(
          rrect,
          isPressed ? (isBass ? bassKeyPaint : activeKeyPaint) : whiteKeyPaint,
        );
        canvas.drawRRect(rrect, whiteBorderPaint);

        if (isPressed) {
          final label = ChordParser.spanishScale[noteVal % 12];
          final textPainter = TextPainter(
            text: TextSpan(
              text: label,
              style: GoogleFonts.outfit(
                color: isBass ? Colors.white : Colors.black,
                fontWeight: FontWeight.w900,
                fontSize: label.length > 2 ? 7.5 : 8.5,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          textPainter.paint(
            canvas,
            Offset(x + (keyWidth - textPainter.width) / 2, size.height - 16),
          );
        }
      }
    }

    // Teclas Negras en 2 octavas (1: DO#, 3: RE#, 6: FA#, 8: SOL#, 10: LA#)
    const Map<int, double> blackOffsetsInOctave = {
      1: 0.72,
      3: 1.72,
      6: 3.72,
      8: 4.72,
      10: 5.72,
    };

    final double blackKeyWidth = keyWidth * 0.66;
    final double blackKeyHeight = size.height * 0.62;

    for (int oct = 0; oct < octaves; oct++) {
      blackOffsetsInOctave.forEach((semi, whitePos) {
        final int noteVal = oct * 12 + semi;
        final double x = ((oct * whitePerOctave + whitePos) * keyWidth) - (blackKeyWidth / 2);
        final bool isPressed = activeKeys.contains(noteVal);
        final bool isBass = bassKey != null && noteVal == bassKey;

        final rrect = RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 0, blackKeyWidth, blackKeyHeight),
          const Radius.circular(3.5),
        );

        canvas.drawRRect(
          rrect,
          isPressed ? (isBass ? bassKeyPaint : activeKeyPaint) : blackKeyPaint,
        );
        canvas.drawRRect(rrect, whiteBorderPaint);

        if (isPressed) {
          final glowPaint = Paint()
            ..color = (isBass ? _bassColor : Colors.amber).withValues(alpha: 0.45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
          canvas.drawRRect(rrect, glowPaint);

          final label = ChordParser.spanishScale[semi];
          final textPainter = TextPainter(
            text: TextSpan(
              text: label,
              style: GoogleFonts.outfit(
                color: isBass ? Colors.white : Colors.black,
                fontWeight: FontWeight.w900,
                fontSize: label.length > 3 ? 6.2 : 6.8,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          textPainter.paint(
            canvas,
            Offset(x + (blackKeyWidth - textPainter.width) / 2, blackKeyHeight - 14),
          );
        }
      });
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
