import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neom_core/app_config.dart';
import 'package:neom_core/utils/enums/app_in_use.dart';
import 'package:neom_home/data/translations/home_es_translations.dart';
import 'package:neom_home/ui/web/right_sidebar.dart';
import 'package:sint/sint.dart';

class _TestTranslations extends Translations {
  @override
  Map<String, Map<String, String>> get keys => {
        'es': HomeEsTranslations.values,
        'en': HomeEsTranslations.values,
      };
}

void main() {
  testWidgets(
    'EMXI RightSidebar omits FIL Guadalajara 2026 card and renders Agendar reunión con EMXI ally CTA',
    (tester) async {
      AppConfig.instance.appInUse = AppInUse.e;
      AppConfig.instance.isGuestMode = false;

      tester.view.physicalSize = const Size(1440, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.reset());

      await tester.pumpWidget(
        SintMaterialApp(
          translations: _TestTranslations(),
          locale: const Locale('es'),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: RightSidebar(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final agendaTitleFinder = find.text('Agendar reunión con EMXI');
      await tester.scrollUntilVisible(
        agendaTitleFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(agendaTitleFinder, findsOneWidget);
      expect(find.text('Conviértete en aliado de EMXI'), findsOneWidget);
      expect(find.text('FIL Guadalajara 2026'), findsNothing);
      expect(find.text('Agendar Reunión · FIL GDL 2026'), findsNothing);
    },
  );
}
