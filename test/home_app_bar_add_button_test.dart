import 'package:firebase_auth/firebase_auth.dart' as fba;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:neom_commons/utils/auth_guard.dart';
import 'package:neom_commons/utils/constants/translations/app_translation_constants.dart';
import 'package:neom_core/app_config.dart';
import 'package:neom_core/domain/model/app_profile.dart';
import 'package:neom_core/domain/model/app_user.dart';
import 'package:neom_core/domain/use_cases/login_service.dart';
import 'package:neom_core/domain/use_cases/user_service.dart';
import 'package:neom_core/utils/constants/app_route_constants.dart';
import 'package:neom_core/utils/enums/app_in_use.dart';
import 'package:neom_core/utils/enums/auth_status.dart';
import 'package:neom_home/ui/home_controller.dart';
import 'package:neom_home/ui/widgets/home_app_bar.dart';
import 'package:neom_home/utils/constants/home_constants.dart';
import 'package:sint/sint.dart';

final Uint8List _transparentPng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _TestAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin') {
      return const StandardMessageCodec().encodeMessage(<String, dynamic>{})!;
    }
    return ByteData.sublistView(_transparentPng);
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async => '{}';
}

class _FakeFbaUser extends Fake implements fba.User {
  @override
  String get uid => 'user_123';
}

class _FakeLoginService extends Fake implements LoginService {
  AuthStatus status;
  final fba.User? currentFbaUser;

  _FakeLoginService({required this.status, this.currentFbaUser});

  @override
  AuthStatus getAuthStatus() => status;

  @override
  void setAuthStatus(AuthStatus newStatus) {
    status = newStatus;
  }

  @override
  fba.User? get fbaUser => currentFbaUser;
}

class _FakeUserService extends Fake implements UserService {
  @override
  AppUser user = AppUser(id: 'user_123', email: 'autor@emxi.org');

  @override
  AppProfile profile = AppProfile(id: 'profile_123', name: 'Autor EMXI');
}

void main() {
  final previousAppInUse = AppConfig.instance.appInUse;
  final previousGuest = AppConfig.instance.isGuestMode;

  setUp(() {
    Sint.reset();
    AppConfig.instance.appInUse = AppInUse.e;
    AuthGuard.pendingRedirectRoute = null;
    AuthGuard.pendingRedirectArgs = null;
  });

  tearDown(() {
    Sint.reset();
    AppConfig.instance.appInUse = previousAppInUse;
    AppConfig.instance.isGuestMode = previousGuest;
  });

  testWidgets('HomeAppBar shows + icon in guest mode and tapping it opens AuthGuard login prompt', (tester) async {
    AppConfig.instance.isGuestMode = true;

    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: _TestAssetBundle(),
        child: SintApp(
          initialRoute: '/',
          sintPages: [
            SintPage(
              name: '/',
              page: () => const Scaffold(
                appBar: HomeAppBar(profileImg: '', profileId: ''),
                body: SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.add_box_outlined), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add_box_outlined));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(AppTranslationConstants.accountRequired), findsOneWidget);
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('HomeAppBar events icon on EMXI triggers AuthGuard in guest mode and navigates when authenticated', (tester) async {
    AppConfig.instance.appInUse = AppInUse.e;
    AppConfig.instance.isGuestMode = true;

    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: _TestAssetBundle(),
        child: SintApp(
          initialRoute: '/',
          sintPages: [
            SintPage(
              name: '/',
              page: () => const Scaffold(
                appBar: HomeAppBar(profileImg: '', profileId: ''),
                body: SizedBox.shrink(),
              ),
            ),
            SintPage(
              name: AppRouteConstants.events,
              page: () => const Scaffold(body: Text('Events Screen')),
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    final eventsFinder = find.byType(FaIcon).first;
    expect(eventsFinder, findsOneWidget);

    await tester.tap(eventsFinder);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(AppTranslationConstants.accountRequired), findsOneWidget);
    expect(AuthGuard.pendingRedirectRoute, AppRouteConstants.events);
    expect(find.text('Events Screen'), findsNothing);

    await tester.tap(find.text(AppTranslationConstants.continueExploring));
    await tester.pumpAndSettle();

    AppConfig.instance.isGuestMode = false;
    Sint.put<LoginService>(
      _FakeLoginService(
        status: AuthStatus.loggedIn,
        currentFbaUser: _FakeFbaUser(),
      ),
    );
    Sint.put<UserService>(_FakeUserService());

    await tester.tap(eventsFinder);
    await tester.pumpAndSettle();

    expect(find.text('Events Screen'), findsOneWidget);
  });

  testWidgets('Authenticated user sees + icon and modalBottomAddMenu renders items without RenderErrorBox', (tester) async {
    AppConfig.instance.isGuestMode = false;
    Sint.put<LoginService>(
      _FakeLoginService(
        status: AuthStatus.loggedIn,
        currentFbaUser: _FakeFbaUser(),
      ),
    );
    Sint.put<UserService>(_FakeUserService());
    Sint.put<HomeController>(HomeController(enablePostLoginTasks: false));

    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: _TestAssetBundle(),
        child: SintApp(
          initialRoute: '/',
          sintPages: [
            SintPage(
              name: '/',
              page: () => const Scaffold(
                appBar: HomeAppBar(profileImg: '', profileId: 'profile_123'),
                body: SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.add_box_outlined), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add_box_outlined));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    for (final item in HomeConstants.bottomMenuItems) {
      expect(find.text(item.title), findsOneWidget);
    }
    expect(find.byIcon(Icons.close), findsOneWidget);
  });
}
