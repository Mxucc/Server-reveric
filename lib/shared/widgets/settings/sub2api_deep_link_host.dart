// 职责: 在应用根导航挂载后消费 Sub2API 一键接入深链，自动配置供应商并弹出双语反馈提示。
// 关联文件:
//   lib/main.dart
//   lib/shared/services/app_deep_links.dart
//   lib/shared/services/ai/sub2api_connect_orchestrator.dart
//   lib/shared/services/ai/sub2api_connection.dart
//   lib/shared/widgets/settings/sub2api_connection_section.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/design-system.md
//   .agents/rules/error-handling.md
//   .agents/rules/hooks.md
//   .agents/rules/i18n.md
//   .agents/rules/state-management.md

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../components/dialog_feedback.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../providers/settings_providers.dart';
import '../../services/ai/sub2api_connect_orchestrator.dart';
import '../../services/ai/sub2api_connection.dart';
import '../../services/app_deep_links.dart';
import 'sub2api_connection_section.dart';

final _log = AppLogger.forModule('Sub2apiDeepLinkHost');

class Sub2apiDeepLinkHost extends HookConsumerWidget {
  const Sub2apiDeepLinkHost({
    super.key,
    required this.navigatorKey,
    required this.settingsReady,
    this.onActivateWindow,
    this.router,
    this.httpClient,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final bool settingsReady;
  final Future<void> Function()? onActivateWindow;
  final AppDeepLinkRouter? router;
  final http.Client? httpClient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueRef = useRef<Future<void>>(Future<void>.value());

    useEffect(() {
      if (!settingsReady) {
        return null;
      }
      var disposed = false;
      final activeRouter = router ?? AppDeepLinkRouter.instance;

      Future<void> handleUri(Uri uri) async {
        if (disposed) {
          return;
        }
        final activateWindow = onActivateWindow;
        if (activateWindow != null) {
          unawaited(activateWindow().catchError((Object _) {}));
        }
        try {
          const orchestrator = Sub2apiConnectOrchestrator();
          final result = await orchestrator.connectWithSettingsNotifier(
            uri: uri,
            readSettings: () => ref.read(appSettingsNotifierProvider.future),
            readNotifier: () => ref.read(appSettingsNotifierProvider.notifier),
            httpClient: httpClient,
          );
          if (disposed) {
            return;
          }
          final navContext = navigatorKey.currentContext ?? context;
          if (!navContext.mounted) {
            return;
          }
          final message = result.syncedModelCount > 0
              ? navContext.t(
                  LocaleKeys.providerSub2apiDeeplinkConnectedWithModels,
                  namedArgs: {
                    'name': result.provider.displayName,
                    'count': '${result.syncedModelCount}',
                  },
                )
              : navContext.t(
                  LocaleKeys.providerSub2apiDeeplinkConnectedNoModels,
                  namedArgs: {'name': result.provider.displayName},
                );
          _showToast(
            navContext,
            message: message,
            variant: DialogToastVariant.success,
          );
        } on Sub2apiConnectionException catch (error) {
          if (disposed) {
            return;
          }
          final navContext = navigatorKey.currentContext ?? context;
          if (!navContext.mounted) {
            return;
          }
          _showToast(
            navContext,
            message: sub2apiConnectionErrorText(navContext, error),
            variant: DialogToastVariant.error,
          );
        } catch (error, stackTrace) {
          _log.error(
            'Sub2API deep-link setup failed type=${error.runtimeType}',
            error: error,
            stackTrace: stackTrace,
          );
          if (disposed) {
            return;
          }
          final navContext = navigatorKey.currentContext ?? context;
          if (!navContext.mounted) {
            return;
          }
          _showToast(
            navContext,
            message: navContext.t(LocaleKeys.providerSub2apiErrorServer),
            variant: DialogToastVariant.error,
          );
        }
      }

      final unsubscribe = activeRouter.listenSub2apiConnect((uri) {
        queueRef.value = queueRef.value
            .then((_) => handleUri(uri))
            .catchError((Object _) {});
      });

      return () {
        disposed = true;
        unsubscribe();
      };
    }, [settingsReady, navigatorKey, onActivateWindow, router, httpClient]);

    return const SizedBox.shrink();
  }

  void _showToast(
    BuildContext context, {
    required String message,
    required DialogToastVariant variant,
  }) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: DialogToast(variant: variant, child: Text(message)),
      ),
    );
  }
}
