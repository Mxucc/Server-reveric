// 职责: 编排 Sub2API 深链一键接入 — 兑换一次性票据、落库或更新供应商、自动拉取四类模型并补齐首次默认对话模型。
// 关联文件:
//   lib/shared/services/ai/sub2api_connection.dart
//   lib/shared/services/ai/new_api.dart
//   lib/shared/services/app_deep_links.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/widgets/settings/sub2api_deep_link_host.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/error-handling.md
//   .agents/rules/service-naming.md
//   .agents/rules/state-management.md

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../providers/settings_providers.dart';
import '../../utils/random_id.dart';
import '../proxy_client.dart';
import 'new_api.dart';
import 'sub2api_connection.dart';

final _log = AppLogger.forModule('Sub2apiConnectOrchestrator');

class Sub2apiDeepLinkConnectResult {
  const Sub2apiDeepLinkConnectResult({
    required this.provider,
    required this.syncedModelCount,
    required this.createdNewProvider,
    this.autoSelectedChatModelId,
  });

  final AiProvider provider;
  final int syncedModelCount;
  final bool createdNewProvider;
  final String? autoSelectedChatModelId;
}

class Sub2apiConnectOrchestrator {
  const Sub2apiConnectOrchestrator();

  /// 从 Sub2API 深链完成票据兑换（或读取离线直传参数）、供应商落库、模型同步与默认对话模型初始化。
  Future<Sub2apiDeepLinkConnectResult> connectFromUri({
    required Uri uri,
    required Future<AppSettings> Function() readSettings,
    required Future<String> Function(AiProvider config) addCustomProvider,
    required Future<void> Function(AiProvider config) updateProvider,
    required Future<void> Function(String optionId) setDefaultChatModel,
    http.Client? httpClient,
  }) async {
    final intent = parseSub2apiConnectUri(uri);
    if (intent == null) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.invalid_deep_link,
      );
    }

    final initialSettings = await readSettings();
    final ownsClient = httpClient == null;
    final client =
        httpClient ??
        IOClient(await createProxyHttpClient(initialSettings.networkProxy));

    try {
      final String gatewayBaseUrl;
      final String apiKey;
      final String explicitName;

      switch (intent) {
        case Sub2apiTicketConnectIntent():
          final redeemed = await Sub2apiConnectionClient(
            httpClient: client,
          ).redeemLaunchTicket(
            siteOrigin: intent.siteOrigin,
            ticket: intent.ticket,
          );
          gatewayBaseUrl = redeemed.gatewayBaseUrl;
          apiKey = redeemed.apiKey;
          explicitName = intent.name ?? redeemed.siteName;
        case Sub2apiDirectConnectIntent():
          gatewayBaseUrl = intent.gatewayBaseUrl;
          apiKey = intent.apiKey;
          explicitName = intent.name ?? '';
      }

      // 兑换网络往返期间设置可能发生变更，落库前重新读取最新快照。
      final currentSettings = await readSettings();
      final normalizedGateway = sub2apiGatewayBaseUrl(gatewayBaseUrl);
      AiProvider? existing;
      for (final provider in currentSettings.aiSettings.providers) {
        if (provider.type == AiProviderType.sub2api.name &&
            sub2apiGatewayBaseUrl(provider.baseUrl) == normalizedGateway) {
          existing = provider;
          break;
        }
      }

      final fallbackName = explicitName.trim().isNotEmpty
          ? explicitName.trim()
          : 'Sub2API';
      final resolvedName = existing == null
          ? fallbackName
          : (existing.name.trim().isEmpty ||
                    (existing.name == 'Sub2API' &&
                        explicitName.trim().isNotEmpty))
          ? fallbackName
          : existing.name;

      final baseProvider = existing != null
          ? existing.copyWith(
              name: resolvedName,
              baseUrl: normalizedGateway,
              apiKey: apiKey,
              updatedAt: DateTime.now(),
            )
          : AiProvider(
              id: buildRandomId('prv', length: 6),
              name: resolvedName,
              builtin: false,
              type: AiProviderType.sub2api.name,
              enabled: false,
              apiKey: apiKey,
              baseUrl: normalizedGateway,
              models: const [],
              imageModels: const [],
              videoModels: const [],
              audioModels: const [],
              asrModels: const [],
              embeddingModels: const [],
              temperature: 0.7,
              maxTurns: 512,
              proxyUrl: '',
              proxyUsername: '',
              proxyPassword: '',
              updatedAt: DateTime.now(),
              deletedAt: DateTime.fromMillisecondsSinceEpoch(0),
            );

      Map<AiModelKind, List<String>>? discovered;
      var syncedCount = 0;
      try {
        discovered = await NewApiClient(
          baseProvider,
        ).modelIdsByKind(httpClient: client);
        for (final list in discovered.values) {
          syncedCount += list.length;
        }
      } catch (error) {
        _log.warning(
          'Sub2API deep-link model sync skipped id=${baseProvider.id} type=${error.runtimeType}',
        );
      }

      final withModels = discovered == null
          ? baseProvider
          : baseProvider.copyWith(
              models: _mergeModels(
                discovered[AiModelKind.chat] ?? const [],
                baseProvider.models,
              ),
              imageModels: _mergeModels(
                discovered[AiModelKind.image] ?? const [],
                baseProvider.imageModels,
              ),
              videoModels: _mergeModels(
                discovered[AiModelKind.video] ?? const [],
                baseProvider.videoModels,
              ),
              audioModels: _mergeModels(
                discovered[AiModelKind.audio] ?? const [],
                baseProvider.audioModels,
              ),
            );

      final finalProvider = withModels.copyWith(
        enabled: withModels.enableValidationMessage == null,
        updatedAt: DateTime.now(),
      );

      if (existing != null) {
        await updateProvider(finalProvider);
      } else {
        await addCustomProvider(finalProvider);
      }

      String? selectedChatOptionId;
      if (finalProvider.isValid && finalProvider.availableModels.isNotEmpty) {
        final afterSave = await readSettings();
        final currentDefault = afterSave.aiSettings.findModelOptionById(
          kind: AiModelKind.chat,
          optionId: afterSave.aiSettings.defaultChatModelId,
        );
        if (currentDefault == null) {
          final candidateOptionId =
              '${finalProvider.id}::${finalProvider.availableModels.first}';
          if (afterSave.aiSettings.findModelOptionById(
                kind: AiModelKind.chat,
                optionId: candidateOptionId,
              ) !=
              null) {
            await setDefaultChatModel(candidateOptionId);
            selectedChatOptionId = candidateOptionId;
          }
        }
      }

      return Sub2apiDeepLinkConnectResult(
        provider: finalProvider,
        syncedModelCount: syncedCount,
        createdNewProvider: existing == null,
        autoSelectedChatModelId: selectedChatOptionId,
      );
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  /// 通过 Riverpod 容器或 `WidgetRef` 执行 Sub2API 深链一键接入。
  Future<Sub2apiDeepLinkConnectResult> connectWithSettingsNotifier({
    required Uri uri,
    required Future<AppSettings> Function() readSettings,
    required AppSettingsNotifier Function() readNotifier,
    http.Client? httpClient,
  }) {
    return connectFromUri(
      uri: uri,
      readSettings: readSettings,
      addCustomProvider: (config) => readNotifier().addCustomProvider(config),
      updateProvider: (config) => readNotifier().setAiProviderConfig(config),
      setDefaultChatModel: (optionId) => readNotifier()
          .setDefaultAiModelForKind(AiModelKind.chat, optionId),
      httpClient: httpClient,
    );
  }
}

List<String> _mergeModels(List<String> discovered, List<String> existing) {
  final seen = <String>{};
  final merged = <String>[];
  for (final model in [...discovered, ...existing]) {
    final trimmed = model.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      merged.add(trimmed);
    }
  }
  return merged;
}
