import 'dart:async';

import 'package:expense_mate/Feature/pin/view/pin_lock_view.dart';
import 'package:expense_mate/Core/service/pin_service.dart';
import 'package:expense_mate/Core/Database/repository_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Routes & Services Imports
import 'package:expense_mate/Core/routes/page_routes.dart';
import 'package:expense_mate/Core/routes/app_routes.dart';
import 'package:expense_mate/Core/constants/app_keys.dart';
import 'package:expense_mate/Core/service/notification_service.dart';
import 'package:expense_mate/Core/service/storage_service.dart';
import 'package:expense_mate/Core/theme/custom_theme.dart';
import 'package:expense_mate/Core/localization/app_translations.dart';

import 'package:expense_mate/Core/Database/sync/sync_manager.dart';
// Controllers Imports
import 'package:expense_mate/Feature/settings/controller/settings_controller.dart';
import 'package:expense_mate/Feature/reports/controller/report_controller.dart';
import 'package:expense_mate/Feature/transactions/controller/transcation_controller.dart';
import 'package:expense_mate/Feature/committee/controller/committe_controller.dart';
import 'package:hive_flutter/hive_flutter.dart';

bool _passwordRecoveryPending = false;
bool _appFirstFrameReady = false;
bool _recoveryNavigationScheduled = false;

void _openPasswordRecoveryScreen() {
  _passwordRecoveryPending = true;

  if (!_appFirstFrameReady || _recoveryNavigationScheduled) {
    return;
  }

  _recoveryNavigationScheduled = true;

  WidgetsBinding.instance.addPostFrameCallback((_) {
    _recoveryNavigationScheduled = false;

    if (!_appFirstFrameReady || !_passwordRecoveryPending) {
      return;
    }

    _passwordRecoveryPending = false;

    Get.offAllNamed(AppRoutes.resetPassword);
  });
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Local Database Initialization
  RepositoryProvider.instance.database;

  // 2. Existing Hive Storage Initialization
  await StorageService.init();

  // 3. Supabase Initialization
  await Supabase.initialize(
    url: 'https://epjzyrjxrhbfdyrbdsli.supabase.co',
    publishableKey: 'sb_publishable_2VnrpBbdOhiJpqw74rhufg_rp8GgJ_p',
  );
  Supabase.instance.client.auth.onAuthStateChange.listen(
    (authState) {
      if (authState.event == AuthChangeEvent.passwordRecovery) {
        debugPrint('PASSWORD RECOVERY EVENT RECEIVED');

        _openPasswordRecoveryScreen();
      }
    },
    onError: (error, stackTrace) {
      debugPrint('AUTH STATE LISTENER ERROR: $error');
    },
  );
  Get.put(SyncManager(), permanent: true);

  // 4. Notification Service
  final notificationService = NotificationService();
  await notificationService.init();
  await notificationService.requestPermission();
  Get.put(notificationService, permanent: true);

  // 5. Global State Controllers Injection
  final settingsController = Get.put(SettingsController(), permanent: true);

  Get.put(ReportController(), permanent: true);
  Get.put(TransactionsController(), permanent: true);
  final committeeController = Get.put(
    CommitteeController.instance,
    permanent: true,
  );
  final settingsBox = Hive.box(AppKeys.settingsBox);
  Future<void> syncCommitteeReminders() async {
    try {
      await notificationService.syncCommitteeReminders(
        occurrences: committeeController.reminderOccurrences,
        enabled: settingsBox.get(
          AppKeys.committeeReminderEnabledKey,
          defaultValue: true,
        ),
        daysBefore: settingsBox.get(
          AppKeys.committeeReminderDaysBeforeKey,
          defaultValue: 1,
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('Unable to sync committee reminders: $error\n$stackTrace');
    }
  }

  await syncCommitteeReminders();
  committeeController.committees.listen((_) => syncCommitteeReminders());

  runApp(ExpenseMateApp(settingsController: settingsController));
}

class ExpenseMateApp extends StatefulWidget {
  final SettingsController settingsController;

  const ExpenseMateApp({super.key, required this.settingsController});

  @override
  State<ExpenseMateApp> createState() => _ExpenseMateAppState();
}

class _ExpenseMateAppState extends State<ExpenseMateApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _appFirstFrameReady = true;

    if (_passwordRecoveryPending) {
      _openPasswordRecoveryScreen();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Requires local authentication after two minutes away when a PIN is
  /// configured; otherwise the signed-in session must be renewed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    final pin = PinService.instance;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _backgroundedAt ??= DateTime.now();
      return;
    }

    if (state != AppLifecycleState.resumed) return;
    // Do not interrupt an active password recovery session.
    if (Get.currentRoute == AppRoutes.resetPassword ||
        _passwordRecoveryPending) {
      _backgroundedAt = null;
      return;
    }

    final backgroundedAt = _backgroundedAt;
    _backgroundedAt = null;
    if (backgroundedAt == null ||
        DateTime.now().difference(backgroundedAt) < _sessionTimeout) {
      return;
    }

    if (Supabase.instance.client.auth.currentSession == null) {
      if (Get.currentRoute != AppRoutes.login &&
          Get.currentRoute != AppRoutes.splash) {
        Get.offAllNamed(AppRoutes.login);
      }
      return;
    }

    if (!pin.isPinSet) {
      unawaited(_expireSession());
      return;
    }

    pin.lock();
    final current = Get.currentRoute;
    if (current == AppRoutes.pinLock || current == AppRoutes.splash) {
      return;
    }

    Get.offAllNamed(
      AppRoutes.pinLock,
      arguments: {PinLockView.argNextRoute: AppRoutes.home},
    );
  }

  SettingsController get settingsController => widget.settingsController;

  static const Duration _sessionTimeout = PinService.gracePeriod;

  DateTime? _backgroundedAt;
  bool _isExpiringSession = false;

  Future<void> _expireSession() async {
    if (_isExpiringSession) return;
    _isExpiringSession = true;

    try {
      await Supabase.instance.client.auth.signOut();
      Get.offAllNamed(AppRoutes.login);
      await WidgetsBinding.instance.endOfFrame;
      await Get.dialog<void>(
        Builder(
          builder: (context) {
            final colors = Theme.of(context).colorScheme;

            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
                side: BorderSide(color: colors.outlineVariant),
              ),
              titlePadding: const EdgeInsets.fromLTRB(28, 30, 28, 0),
              contentPadding: const EdgeInsets.fromLTRB(28, 14, 28, 0),
              actionsPadding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
              title: Column(
                children: [
                  Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [colors.primary, colors.secondary],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: colors.primary.withValues(alpha: 0.24),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.lock_clock_rounded,
                      size: 36,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'Session expired'.tr,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              content: Text(
                'For your security, you were signed out after 2 minutes of '
                        'inactivity. Log in again to continue.'
                    .tr,
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(height: 1.6, fontSize: 14),
              ),
              actions: [
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: Get.back,
                    icon: const Icon(Icons.login_rounded, size: 19),
                    label: Text(
                      'Login again'.tr,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        barrierDismissible: false,
      );
    } catch (error) {
      debugPrint('Unable to expire the session: $error');
      Get.snackbar(
        'Session expired'.tr,
        'Unable to end your session. Please try logging in again.'.tr,
        snackPosition: SnackPosition.BOTTOM,
      );
    } finally {
      _isExpiringSession = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(
      () => GetMaterialApp(
        title: 'Expense Mate'.tr,
        debugShowCheckedModeBanner: false,
        translations: AppTranslations(),
        locale: Get.locale ?? Locale(settingsController.selectedLanguage.value),
        fallbackLocale: const Locale('en'),
        supportedLocales: AppTranslations.languageCodes
            .map((code) => Locale(code))
            .toList(),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        localeResolutionCallback: AppTranslations.resolveFrameworkLocale,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: settingsController.isDarkMode.value
            ? ThemeMode.dark
            : ThemeMode.light,
        initialRoute: AppRoutes.splash,
        getPages: AppPages.pages,
      ),
    );
  }
}
