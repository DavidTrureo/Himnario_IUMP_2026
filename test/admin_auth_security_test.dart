import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:himnario_iump/features/hymns/domain/hymn.dart';

void main() {
  group('Admin Authentication Security Tests', () {
    test('resolveProfileIdentity mapea perfiles válidos y rechaza desconocidos', () {
      expect(
        AdminModeNotifier.resolveProfileIdentity('david'),
        (email: 'david@himnario.com', adminName: 'David'),
      );
      expect(
        AdminModeNotifier.resolveProfileIdentity('mariapaz'),
        (email: 'mariapaz@himnario.com', adminName: 'María Paz'),
      );
      expect(
        AdminModeNotifier.resolveProfileIdentity('admin'),
        (email: 'admin@himnario.com', adminName: 'Administrador General'),
      );
      expect(AdminModeNotifier.resolveProfileIdentity('intruder'), isNull);
    });

    test('el código fuente en lib/ no contiene PINs ni contraseñas hardcodeadas de administrador', () {
      final homeSource = File('lib/features/home/presentation/home_screen.dart').readAsStringSync();
      final hymnSource = File('lib/features/hymns/domain/hymn.dart').readAsStringSync();

      // Verifica que no existan pistas de PIN visibles en UI ni contraseñas hardcodeadas
      expect(RegExp(r'PIN\s*\(\d+\)').hasMatch(homeSource), isFalse);
      expect(hymnSource.contains('authPassword ='), isFalse);
      expect(RegExp(r"input\s*!=\s*'[^']+'").hasMatch(hymnSource), isFalse);
      expect(RegExp(r"clean\s*==\s*'[^']+'").hasMatch(hymnSource), isFalse);
    });
  });
}
