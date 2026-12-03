// 职责: Sub2API 快捷接入面板 — 支持一键粘贴接入配置、JWT 登录令牌防呆换取及站点账号拉取或创建 API 密钥。
// 关联文件:
//   lib/shared/services/ai/sub2api_connection.dart
//   lib/shared/services/ai/new_api.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/models/ai_provider.dart
//   lib/shared/theme/theme.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/design-system.md
//   .agents/rules/enum-naming.md
//   .agents/rules/error-handling.md
//   .agents/rules/hooks.md
//   .agents/rules/i18n.md
//   .agents/rules/widget-decomposition.md

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:http/http.dart' as http;

import '../../components/dialog_feedback.dart';
import '../../components/reveric_badge.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_checkbox.dart';
import '../../components/reveric_segmented_control.dart';
import '../../components/reveric_text_field.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../services/ai/new_api.dart';
import '../../services/ai/sub2api_connection.dart';
import '../../theme/theme.dart';

final _log = AppLogger.forModule('Sub2apiConnectionUi');

enum _Sub2apiAuthMode { token, account }

class Sub2apiAppliedConfig {
  const Sub2apiAppliedConfig({
    this.baseUrl,
    this.apiKey,
    this.name,
    this.modelsByKind,
  });

  final String? baseUrl;
  final String? apiKey;
  final String? name;
  final Map<AiModelKind, List<String>>? modelsByKind;

  int get syncedModelCount {
    final map = modelsByKind;
    if (map == null) {
      return 0;
    }
    var count = 0;
    for (final list in map.values) {
      count += list.length;
    }
    return count;
  }
}

String sub2apiConnectionErrorText(
  BuildContext context,
  Sub2apiConnectionException error,
) {
  final key = switch (error.kind) {
    Sub2apiConnectionErrorKind.invalid_site_url =>
      LocaleKeys.providerSub2apiErrorInvalidSiteUrl,
    Sub2apiConnectionErrorKind.invalid_deep_link =>
      LocaleKeys.providerSub2apiErrorInvalidDeeplink,
    Sub2apiConnectionErrorKind.invalid_credentials ||
    Sub2apiConnectionErrorKind.auth_failed =>
      LocaleKeys.providerSub2apiErrorAuthFailed,
    Sub2apiConnectionErrorKind.two_factor_required =>
      LocaleKeys.providerSub2apiErrorTwoFactorRequired,
    Sub2apiConnectionErrorKind.invalid_two_factor_code =>
      LocaleKeys.providerSub2apiErrorInvalidTwoFactor,
    Sub2apiConnectionErrorKind.captcha_required =>
      LocaleKeys.providerSub2apiErrorCaptchaRequired,
    Sub2apiConnectionErrorKind.ticket_expired =>
      LocaleKeys.providerSub2apiErrorTicketExpired,
    Sub2apiConnectionErrorKind.create_key_rejected =>
      LocaleKeys.providerSub2apiErrorCreateKeyRejected,
    Sub2apiConnectionErrorKind.rate_limited =>
      LocaleKeys.providerSub2apiErrorRateLimited,
    Sub2apiConnectionErrorKind.network_error =>
      LocaleKeys.providerSub2apiErrorNetwork,
    Sub2apiConnectionErrorKind.server_error =>
      LocaleKeys.providerSub2apiErrorServer,
  };
  return context.t(key);
}

Future<Map<AiModelKind, List<String>>?> _tryFetchSub2apiModels(
  AiProvider config, {
  required String gatewayBaseUrl,
  required String apiKey,
  http.Client? httpClient,
}) async {
  try {
    final nextConfig = config.copyWith(baseUrl: gatewayBaseUrl, apiKey: apiKey);
    return await NewApiClient(nextConfig).modelIdsByKind(httpClient: httpClient);
  } catch (error) {
    _log.warning(
      'Sub2API optional model sync skipped id=${config.id} type=${error.runtimeType}',
    );
    return null;
  }
}

void _showSub2apiToast(
  BuildContext context, {
  required String message,
  DialogToastVariant variant = DialogToastVariant.success,
}) {
  if (!context.mounted) {
    return;
  }
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: DialogToast(variant: variant, child: Text(message)),
    ),
  );
}

/// 当用户将 Sub2API 网页登录令牌（JWT）误填入 API Key 输入框时显示的防呆换取条。
class Sub2apiJwtNoticeBanner extends HookWidget {
  const Sub2apiJwtNoticeBanner({
    super.key,
    required this.config,
    required this.baseUrlText,
    required this.jwtText,
    required this.onApply,
    this.httpClient,
  });

  final AiProvider config;
  final String baseUrlText;
  final String jwtText;
  final Future<void> Function(Sub2apiAppliedConfig applied) onApply;
  final http.Client? httpClient;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final exchanging = useState(false);
    final errorMessage = useState<String?>(null);

    Future<void> exchange() async {
      if (exchanging.value) {
        return;
      }
      final siteOrigin = sub2apiSiteOrigin(baseUrlText);
      if (siteOrigin == null) {
        errorMessage.value = context.t(
          LocaleKeys.providerSub2apiErrorInvalidSiteUrl,
        );
        return;
      }
      exchanging.value = true;
      errorMessage.value = null;
      try {
        final client = Sub2apiConnectionClient(
          provider: config,
          httpClient: httpClient,
        );
        final session = await client.exchangeJwt(
          siteUrl: siteOrigin,
          jwtToken: jwtText,
        );
        final targetKey =
            session.preferredKey ??
            await client.createApiKey(
              siteUrl: session.siteOrigin,
              jwtToken: session.jwtToken,
            );
        final syncedModels = !config.hasModels
            ? await _tryFetchSub2apiModels(
                config,
                gatewayBaseUrl: session.gatewayBaseUrl,
                apiKey: targetKey.key,
                httpClient: httpClient,
              )
            : null;
        final applied = Sub2apiAppliedConfig(
          baseUrl: session.gatewayBaseUrl,
          apiKey: targetKey.key,
          modelsByKind: syncedModels,
        );
        await onApply(applied);
        if (context.mounted) {
          final count = applied.syncedModelCount;
          _showSub2apiToast(
            context,
            message: count > 0
                ? context.t(
                    LocaleKeys.providerSub2apiKeyAppliedWithModels,
                    namedArgs: {'count': '$count'},
                  )
                : context.t(LocaleKeys.providerSub2apiConfigApplied),
          );
        }
      } on Sub2apiConnectionException catch (error) {
        if (context.mounted) {
          errorMessage.value = sub2apiConnectionErrorText(context, error);
        }
      } catch (error) {
        _log.warning('Sub2API JWT exchange failed type=${error.runtimeType}');
        if (context.mounted) {
          errorMessage.value = context.t(LocaleKeys.providerSub2apiErrorServer);
        }
      } finally {
        if (context.mounted) {
          exchanging.value = false;
        }
      }
    }

    return Container(
      margin: const EdgeInsets.only(top: RevericSpacing.sm),
      padding: const EdgeInsets.all(RevericSpacing.md),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.warningText.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: RevericSpacing.xxs),
                child: RevericIcon(
                  RevericIcons.warning_circle,
                  size: 16,
                  color: colors.warningText,
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              Expanded(
                child: Text(
                  context.t(LocaleKeys.providerSub2apiJwtDetectedHint),
                  style: typo.uiSmall.copyWith(color: colors.textPrimary),
                ),
              ),
            ],
          ),
          if (errorMessage.value != null) ...[
            const SizedBox(height: RevericSpacing.xs),
            Text(
              errorMessage.value!,
              style: typo.uiSmall.copyWith(color: colors.error),
            ),
          ],
          const SizedBox(height: RevericSpacing.sm),
          RevericButton.primary(
            label: context.t(LocaleKeys.providerSub2apiJwtExchangeAction),
            icon: RevericIcons.lock_key,
            size: RevericButtonSize.compact,
            loading: exchanging.value,
            onPressed: exchange,
          ),
        ],
      ),
    );
  }
}

/// Sub2API 配置面板内的快捷接入折叠区：一键粘贴配置包、令牌或账号登录取密钥。
class Sub2apiConnectionSection extends HookWidget {
  const Sub2apiConnectionSection({
    super.key,
    required this.config,
    required this.currentBaseUrl,
    required this.currentApiKey,
    required this.onApply,
    this.httpClient,
  });

  final AiProvider config;
  final String currentBaseUrl;
  final String currentApiKey;
  final Future<void> Function(Sub2apiAppliedConfig applied) onApply;
  final http.Client? httpClient;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    final expanded = useState(false);
    final authMode = useState(_Sub2apiAuthMode.token);
    final autoFetchModels = useState(!config.hasModels);
    final busy = useState(false);
    final errorMessage = useState<String?>(null);
    final pendingTempToken = useState<String?>(null);
    final session = useState<Sub2apiSiteSession?>(null);

    final siteUrlController = useTextEditingController(
      text: sub2apiSiteOrigin(currentBaseUrl) ?? '',
    );
    final jwtController = useTextEditingController();
    final credentials = useMemoized(_Sub2apiAccountControllers.new);
    useEffect(() => credentials.dispose, [credentials]);

    useEffect(() {
      if (siteUrlController.text.trim().isEmpty) {
        final derived = sub2apiSiteOrigin(currentBaseUrl);
        if (derived != null && derived.isNotEmpty) {
          siteUrlController.text = derived;
        }
      }
      return null;
    }, [currentBaseUrl, siteUrlController]);

    Future<void> pasteSetupJson() async {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      if (!context.mounted) {
        return;
      }
      final parsed = parseSub2apiWorkbenchConfig(clip?.text ?? '');
      if (parsed == null) {
        _showSub2apiToast(
          context,
          message: context.t(LocaleKeys.providerSub2apiConfigInvalid),
          variant: DialogToastVariant.warning,
        );
        return;
      }
      Map<AiModelKind, List<String>>? syncedModels;
      final resolvedUrl = parsed.baseUrl ?? config.effectiveBaseUrl;
      final resolvedKey = parsed.apiKey ?? currentApiKey;
      if (!config.hasModels &&
          resolvedUrl.trim().isNotEmpty &&
          resolvedKey.trim().isNotEmpty &&
          !isSub2apiJwtToken(resolvedKey)) {
        syncedModels = await _tryFetchSub2apiModels(
          config,
          gatewayBaseUrl: resolvedUrl,
          apiKey: resolvedKey,
          httpClient: httpClient,
        );
      }
      final applied = Sub2apiAppliedConfig(
        baseUrl: parsed.baseUrl,
        apiKey: parsed.apiKey,
        name: parsed.name,
        modelsByKind: syncedModels,
      );
      await onApply(applied);
      if (!context.mounted) {
        return;
      }
      final count = applied.syncedModelCount;
      _showSub2apiToast(
        context,
        message: count > 0
            ? context.t(
                LocaleKeys.providerSub2apiKeyAppliedWithModels,
                namedArgs: {'count': '$count'},
              )
            : context.t(LocaleKeys.providerSub2apiConfigApplied),
      );
    }

    Future<void> applyKeyItem(
      Sub2apiSiteSession activeSession,
      Sub2apiApiKeyItem item,
    ) async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      errorMessage.value = null;
      try {
        final syncedModels = autoFetchModels.value
            ? await _tryFetchSub2apiModels(
                config,
                gatewayBaseUrl: activeSession.gatewayBaseUrl,
                apiKey: item.key,
                httpClient: httpClient,
              )
            : null;
        final applied = Sub2apiAppliedConfig(
          baseUrl: activeSession.gatewayBaseUrl,
          apiKey: item.key,
          modelsByKind: syncedModels,
        );
        await onApply(applied);
        if (context.mounted) {
          final count = applied.syncedModelCount;
          _showSub2apiToast(
            context,
            message: count > 0
                ? context.t(
                    LocaleKeys.providerSub2apiKeyAppliedWithModels,
                    namedArgs: {'count': '$count'},
                  )
                : context.t(LocaleKeys.providerSub2apiConfigApplied),
          );
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    Future<void> connectAndFetchKeys() async {
      if (busy.value) {
        return;
      }
      final rawSite = siteUrlController.text.trim();
      final origin = sub2apiSiteOrigin(rawSite);
      if (origin == null) {
        errorMessage.value = context.t(
          LocaleKeys.providerSub2apiErrorInvalidSiteUrl,
        );
        return;
      }
      final client = Sub2apiConnectionClient(
        provider: config,
        httpClient: httpClient,
      );
      busy.value = true;
      errorMessage.value = null;
      try {
        final String jwt;
        if (authMode.value == _Sub2apiAuthMode.token) {
          final rawToken = normalizeSub2apiJwtToken(jwtController.text);
          if (rawToken.isEmpty) {
            errorMessage.value = context.t(
              LocaleKeys.providerSub2apiErrorMissingToken,
            );
            return;
          }
          jwt = rawToken;
        } else {
          final email = credentials.email.text.trim();
          final password = credentials.password.text;
          final totp = credentials.totp.text.trim();
          if (email.isEmpty || password.isEmpty) {
            errorMessage.value = context.t(
              LocaleKeys.providerSub2apiErrorMissingCredentials,
            );
            return;
          }
          jwt = await client.login(
            siteUrl: origin,
            email: email,
            password: password,
            totpCode: totp.isEmpty ? null : totp,
            pendingTempToken: pendingTempToken.value,
          );
          pendingTempToken.value = null;
        }
        final loaded = await client.exchangeJwt(
          siteUrl: origin,
          jwtToken: jwt,
        );
        if (!context.mounted) {
          return;
        }
        session.value = loaded;
        final preferred = loaded.preferredKey;
        if (preferred != null &&
            (currentApiKey.trim().isEmpty || isSub2apiJwtToken(currentApiKey))) {
          final syncedModels = autoFetchModels.value
              ? await _tryFetchSub2apiModels(
                  config,
                  gatewayBaseUrl: loaded.gatewayBaseUrl,
                  apiKey: preferred.key,
                  httpClient: httpClient,
                )
              : null;
          final applied = Sub2apiAppliedConfig(
            baseUrl: loaded.gatewayBaseUrl,
            apiKey: preferred.key,
            modelsByKind: syncedModels,
          );
          await onApply(applied);
          if (context.mounted) {
            final count = applied.syncedModelCount;
            _showSub2apiToast(
              context,
              message: count > 0
                  ? context.t(
                      LocaleKeys.providerSub2apiKeyAppliedWithModels,
                      namedArgs: {'count': '$count'},
                    )
                  : context.t(LocaleKeys.providerSub2apiConfigApplied),
            );
          }
        }
      } on Sub2apiConnectionException catch (error) {
        if (error.kind == Sub2apiConnectionErrorKind.two_factor_required) {
          pendingTempToken.value = error.tempToken;
        } else {
          pendingTempToken.value = null;
        }
        if (context.mounted) {
          errorMessage.value = sub2apiConnectionErrorText(context, error);
        }
      } catch (error) {
        _log.warning('Sub2API connect failed type=${error.runtimeType}');
        if (context.mounted) {
          errorMessage.value = context.t(LocaleKeys.providerSub2apiErrorServer);
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    Future<void> createNewKey() async {
      final activeSession = session.value;
      if (activeSession == null || busy.value) {
        return;
      }
      busy.value = true;
      errorMessage.value = null;
      try {
        final client = Sub2apiConnectionClient(
          provider: config,
          httpClient: httpClient,
        );
        final created = await client.createApiKey(
          siteUrl: activeSession.siteOrigin,
          jwtToken: activeSession.jwtToken,
        );
        final updatedSession = Sub2apiSiteSession(
          siteOrigin: activeSession.siteOrigin,
          gatewayBaseUrl: activeSession.gatewayBaseUrl,
          jwtToken: activeSession.jwtToken,
          keys: [
            created,
            ...activeSession.keys.where((k) => k.key != created.key),
          ],
        );
        if (context.mounted) {
          session.value = updatedSession;
        }
        final syncedModels = autoFetchModels.value
            ? await _tryFetchSub2apiModels(
                config,
                gatewayBaseUrl: updatedSession.gatewayBaseUrl,
                apiKey: created.key,
                httpClient: httpClient,
              )
            : null;
        final applied = Sub2apiAppliedConfig(
          baseUrl: updatedSession.gatewayBaseUrl,
          apiKey: created.key,
          modelsByKind: syncedModels,
        );
        await onApply(applied);
        if (context.mounted) {
          final count = applied.syncedModelCount;
          _showSub2apiToast(
            context,
            message: count > 0
                ? context.t(
                    LocaleKeys.providerSub2apiKeyAppliedWithModels,
                    namedArgs: {'count': '$count'},
                  )
                : context.t(LocaleKeys.providerSub2apiConfigApplied),
          );
        }
      } on Sub2apiConnectionException catch (error) {
        if (context.mounted) {
          errorMessage.value = sub2apiConnectionErrorText(context, error);
        }
      } catch (error) {
        _log.warning('Sub2API key creation failed type=${error.runtimeType}');
        if (context.mounted) {
          errorMessage.value = context.t(LocaleKeys.providerSub2apiErrorServer);
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            RevericButton.secondary(
              label: context.t(LocaleKeys.providerSub2apiPasteConfig),
              icon: RevericIcons.clipboard_text,
              size: RevericButtonSize.compact,
              onPressed: busy.value ? null : pasteSetupJson,
            ),
            InkWell(
              onTap: () => expanded.value = !expanded.value,
              borderRadius: BorderRadius.circular(RevericRadius.small),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.xs,
                  vertical: RevericSpacing.xxs,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RevericIcon(
                      RevericIcons.link,
                      size: RevericSizes.buttonIconSize,
                      color: colors.accent,
                    ),
                    const SizedBox(width: RevericSpacing.xxs),
                    Flexible(
                      child: Text(
                        context.t(LocaleKeys.providerSub2apiConnectSection),
                        style: typo.uiSmallSemibold.copyWith(
                          color: colors.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: RevericSpacing.xxs),
                    RevericIcon(
                      expanded.value
                          ? RevericIcons.expand_less_rounded
                          : RevericIcons.expand_more,
                      size: RevericSizes.buttonIconSize,
                      color: colors.accent,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (expanded.value) ...[
          const SizedBox(height: RevericSpacing.sm),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(RevericSpacing.lg),
            decoration: BoxDecoration(
              color: colors.surfaceContainer.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(RevericRadius.card),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RevericTextField(
                  label: context.t(LocaleKeys.providerSub2apiSiteUrlLabel),
                  hintText: context.t(LocaleKeys.providerSub2apiSiteUrlHint),
                  controller: siteUrlController,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                ),
                const SizedBox(height: RevericSpacing.md),
                RevericSegmentedControl<_Sub2apiAuthMode>(
                  selected: authMode.value,
                  onChanged: (mode) {
                    authMode.value = mode;
                    errorMessage.value = null;
                  },
                  segments: [
                    RevericSegment(
                      value: _Sub2apiAuthMode.token,
                      label: context.t(LocaleKeys.providerSub2apiModeToken),
                    ),
                    RevericSegment(
                      value: _Sub2apiAuthMode.account,
                      label: context.t(LocaleKeys.providerSub2apiModeAccount),
                    ),
                  ],
                ),
                const SizedBox(height: RevericSpacing.md),
                if (authMode.value == _Sub2apiAuthMode.token)
                  RevericTextField(
                    label: context.t(LocaleKeys.providerSub2apiJwtLabel),
                    hintText: context.t(LocaleKeys.providerSub2apiJwtHint),
                    controller: jwtController,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                  )
                else
                  _Sub2apiAccountFields(controllers: credentials),
                const SizedBox(height: RevericSpacing.md),
                MergeSemantics(
                  child: InkWell(
                    onTap: busy.value
                        ? null
                        : () => autoFetchModels.value = !autoFetchModels.value,
                    borderRadius: BorderRadius.circular(RevericRadius.small),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: RevericSpacing.xxs,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 24,
                            height: 24,
                            child: RevericCheckbox(
                              value: autoFetchModels.value,
                              onChanged: busy.value
                                  ? null
                                  : (v) => autoFetchModels.value = v,
                            ),
                          ),
                          const SizedBox(width: RevericSpacing.sm),
                          Expanded(
                            child: Text(
                              context.t(
                                LocaleKeys.providerSub2apiAutoFetchModels,
                              ),
                              style: typo.uiSmall.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (errorMessage.value != null) ...[
                  const SizedBox(height: RevericSpacing.sm),
                  Text(
                    errorMessage.value!,
                    style: typo.uiSmall.copyWith(color: colors.error),
                  ),
                ],
                const SizedBox(height: RevericSpacing.md),
                Wrap(
                  spacing: RevericSpacing.sm,
                  runSpacing: RevericSpacing.xs,
                  children: [
                    RevericButton.primary(
                      label: context.t(
                        LocaleKeys.providerSub2apiFetchKeysAction,
                      ),
                      size: RevericButtonSize.compact,
                      loading: busy.value,
                      onPressed: connectAndFetchKeys,
                    ),
                    if (session.value != null)
                      RevericButton.secondary(
                        label: context.t(
                          LocaleKeys.providerSub2apiCreateKeyAction,
                        ),
                        icon: RevericIcons.add,
                        size: RevericButtonSize.compact,
                        onPressed: busy.value ? null : createNewKey,
                      ),
                  ],
                ),
                if (session.value case final activeSession?) ...[
                  const SizedBox(height: RevericSpacing.md),
                  _Sub2apiSessionKeysView(
                    session: activeSession,
                    currentApiKey: currentApiKey,
                    busy: busy.value,
                    onSelectKey: (item) => applyKeyItem(activeSession, item),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Sub2apiAccountControllers {
  final TextEditingController email = TextEditingController();
  final TextEditingController password = TextEditingController();
  final TextEditingController totp = TextEditingController();

  void dispose() {
    email.dispose();
    password.dispose();
    totp.dispose();
  }
}

class _Sub2apiAccountFields extends StatelessWidget {
  const _Sub2apiAccountFields({required this.controllers});

  final _Sub2apiAccountControllers controllers;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RevericTextField(
          label: context.t(LocaleKeys.providerSub2apiEmailLabel),
          hintText: context.t(LocaleKeys.providerSub2apiEmailHint),
          controller: controllers.email,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          enableSuggestions: false,
        ),
        const SizedBox(height: RevericSpacing.md),
        RevericTextField(
          label: context.t(LocaleKeys.providerSub2apiPasswordLabel),
          hintText: context.t(LocaleKeys.providerSub2apiPasswordHint),
          controller: controllers.password,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
        ),
        const SizedBox(height: RevericSpacing.md),
        RevericTextField(
          label: context.t(LocaleKeys.providerSub2apiTotpLabel),
          hintText: context.t(LocaleKeys.providerSub2apiTotpHint),
          controller: controllers.totp,
          keyboardType: TextInputType.number,
          autocorrect: false,
          enableSuggestions: false,
        ),
      ],
    );
  }
}

class _Sub2apiSessionKeysView extends StatelessWidget {
  const _Sub2apiSessionKeysView({
    required this.session,
    required this.currentApiKey,
    required this.busy,
    required this.onSelectKey,
  });

  final Sub2apiSiteSession session;
  final String currentApiKey;
  final bool busy;
  final ValueChanged<Sub2apiApiKeyItem> onSelectKey;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Divider(
          height: RevericSizes.dividerThickness,
          color: colors.borderSubtle,
        ),
        const SizedBox(height: RevericSpacing.sm),
        Text(
          context.t(
            LocaleKeys.providerSub2apiGatewayResolved,
            namedArgs: {'url': session.gatewayBaseUrl},
          ),
          style: typo.uiSmall.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: RevericSpacing.sm),
        if (session.keys.isEmpty)
          Text(
            context.t(LocaleKeys.providerSub2apiKeysEmpty),
            style: typo.uiSmall.copyWith(color: colors.textSecondary),
          )
        else
          Column(
            children: [
              for (var i = 0; i < session.keys.length; i++) ...[
                if (i > 0) const SizedBox(height: RevericSpacing.xs),
                _Sub2apiKeyRow(
                  item: session.keys[i],
                  isCurrent: currentApiKey.trim() == session.keys[i].key,
                  busy: busy,
                  onSelect: () => onSelectKey(session.keys[i]),
                ),
              ],
            ],
          ),
      ],
    );
  }
}

class _Sub2apiKeyRow extends StatelessWidget {
  const _Sub2apiKeyRow({
    required this.item,
    required this.isCurrent,
    required this.busy,
    required this.onSelect,
  });

  final Sub2apiApiKeyItem item;
  final bool isCurrent;
  final bool busy;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.md,
        vertical: RevericSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(
          color: isCurrent ? colors.additionBorder : colors.borderSubtle,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: RevericSpacing.xs,
                  runSpacing: RevericSpacing.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.name.isEmpty ? 'API Key' : item.name,
                      style: typo.uiSmallSemibold.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    if (item.componentDefault)
                      RevericBadge(
                        label: context.t(
                          LocaleKeys.providerSub2apiKeyDefaultBadge,
                        ),
                        color: colors.accent,
                      ),
                    if (item.autoGroup)
                      RevericBadge(
                        label: context.t(
                          LocaleKeys.providerSub2apiKeyAutoGroupBadge,
                        ),
                        color: colors.accentWarm,
                      ),
                    if (isCurrent)
                      RevericBadge(
                        label: context.t(
                          LocaleKeys.providerSub2apiKeyInUseBadge,
                        ),
                        color: colors.additionBorder,
                      ),
                  ],
                ),
                const SizedBox(height: RevericSpacing.xxs),
                Text(
                  item.maskedKey,
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          if (!isCurrent)
            RevericButton.secondary(
              label: context.t(LocaleKeys.providerSub2apiUseKeyAction),
              size: RevericButtonSize.compact,
              onPressed: busy ? null : onSelect,
            ),
        ],
      ),
    );
  }
}
