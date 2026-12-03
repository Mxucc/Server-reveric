// 职责: 验证 Sub2API 标准模型分桶、媒体协议、一次性票据深链自动接入、JWT 与站点账号取钥及跨平台设置面板交互。
// 关联文件:
//   lib/shared/services/ai/sub2api_connection.dart
//   lib/shared/services/ai/sub2api_connect_orchestrator.dart
//   lib/shared/services/app_deep_links.dart
//   lib/shared/services/ai/new_api.dart
//   lib/shared/widgets/settings/sub2api_connection_section.dart
//   lib/shared/widgets/settings/sub2api_deep_link_host.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/i18n.md
//   .agents/rules/testing.md

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/components/reveric_text_field.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/ai/image.dart';
import 'package:reveric/shared/services/ai/new_api.dart';
import 'package:reveric/shared/services/ai/sub2api_connection.dart';
import 'package:reveric/shared/services/app_deep_links.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';
import 'package:reveric/shared/widgets/settings/provider_overview.dart';
import 'package:reveric/shared/widgets/settings/provider_type_picker.dart';
import 'package:reveric/shared/widgets/settings/sub2api_connection_section.dart';
import 'package:reveric/shared/widgets/settings/sub2api_deep_link_host.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sampleJwt =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.'
    'eyJzdWIiOiI0MiIsImVtYWlsIjoidXNlckBleGFtcGxlLmNvbSJ9.'
    'SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c';

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==';

AiProvider _sub2apiProvider({
  String baseUrl = 'https://sub2api.example',
  String apiKey = 'sk-sub2api-active',
}) => aiProviderBuiltinById('openai')!.copyWith(
  id: 'prv-sub2api',
  builtin: false,
  type: AiProviderType.sub2api.name,
  name: 'Sub2API',
  baseUrl: baseUrl,
  apiKey: apiKey,
  models: const [],
  imageModels: const [],
  videoModels: const [],
  audioModels: const [],
);

http.Response _json(Object body, [int statusCode = 200]) => http.Response(
  jsonEncode(body),
  statusCode,
  headers: {'content-type': 'application/json'},
);

Widget _wrap(Widget child) {
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
    path: 'assets/translations',
    assetLoader: const MergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
    child: Builder(
      builder: (context) {
        return MaterialApp(
          localizationsDelegates: context.localizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          theme: RevericThemeData.reveric.toThemeData(),
          home: RevericTheme(
            data: RevericThemeData.reveric,
            child: Scaffold(body: child),
          ),
        );
      },
    ),
  );
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());

  test(
    'Sub2API classifies standard OpenAI /v1/models responses without endpointTypes',
    () async {
      final rawModels = [
        'gpt-5.4',
        'claude-sonnet-4-6',
        'gemini-2.5-pro',
        'deepseek-r1',
        'grok-4',
        'gpt-image-1',
        'dall-e-3',
        'grok-imagine-image',
        'grok-2-image-1212',
        'flux-1.1-pro',
        'seedream-5.0-pro',
        'imagen-3.0-generate-002',
        'gemini-3.1-flash-image-preview',
        'wan2.7-image-pro',
        'mj_imagine',
        'grok-imagine-video',
        'sora-2',
        'veo-3.1',
        'doubao-seedance-2-0',
        'kling-v3.0-pro',
        'wan-2.6',
        'hailuo-3-max',
        'minimax-video-01',
        'custom-video-v1',
        'tts-1',
        'gpt-4o-mini-tts',
        'grok-voice',
        'gemini-2.5-flash-tts',
        'speech-2.8-hd',
        'custom-tts',
        'text-embedding-3-large',
        'whisper-1',
      ];
      await http.runWithClient(
        () async {
          final provider = _sub2apiProvider();
          expect(await fetchProviderModels(provider, kind: AiModelKind.chat), [
            'claude-sonnet-4-6',
            'deepseek-r1',
            'gemini-2.5-pro',
            'gpt-5.4',
            'grok-4',
          ]);
          expect(await fetchProviderModels(provider, kind: AiModelKind.image), [
            'dall-e-3',
            'flux-1.1-pro',
            'gemini-3.1-flash-image-preview',
            'gpt-image-1',
            'grok-2-image-1212',
            'grok-imagine-image',
            'imagen-3.0-generate-002',
            'mj_imagine',
            'seedream-5.0-pro',
            'wan2.7-image-pro',
          ]);
          expect(await fetchProviderModels(provider, kind: AiModelKind.video), [
            'custom-video-v1',
            'doubao-seedance-2-0',
            'grok-imagine-video',
            'hailuo-3-max',
            'kling-v3.0-pro',
            'minimax-video-01',
            'sora-2',
            'veo-3.1',
            'wan-2.6',
          ]);
          expect(await fetchProviderModels(provider, kind: AiModelKind.audio), [
            'custom-tts',
            'gemini-2.5-flash-tts',
            'gpt-4o-mini-tts',
            'grok-voice',
            'speech-2.8-hd',
            'tts-1',
          ]);
        },
        () => MockClient((request) async {
          expect(request.url.toString(), 'https://sub2api.example/v1/models');
          expect(
            request.headers['Authorization'],
            'Bearer sk-sub2api-active',
          );
          return _json({
            'object': 'list',
            'data': [
              for (final id in rawModels)
                {'id': id, 'object': 'model', 'owned_by': 'sub2api'},
            ],
          });
        }),
      );
    },
  );

  test(
    'Sub2API executes image, speech and video protocols against normalized /v1 gateway',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('reveric-sub2api-');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => tempDir.path,
          );
      await RevericPaths.initialize();
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            );
        await tempDir.delete(recursive: true);
      });

      final provider = _sub2apiProvider(baseUrl: 'https://sub2api.example');
      await http.runWithClient(
        () async {
          final generated = await AiImageGenerationService(
            provider,
            model: 'grok-imagine-image',
          ).generateImage('A lighthouse', size: '1024x1024');
          expect(
            await File(generated.localFilePath!).readAsBytes(),
            base64Decode(_png),
          );
        },
        () => MockClient((request) async {
          expect(
            request.url.toString(),
            'https://sub2api.example/v1/images/generations',
          );
          expect(request.headers['Authorization'], 'Bearer sk-sub2api-active');
          return _json({
            'data': [
              {'b64_json': _png},
            ],
          });
        }),
      );

      final audioTransport = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://sub2api.example/v1/audio/speech',
        );
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['model'], 'grok-voice');
        expect(body['voice'], 'alloy');
        return http.Response.bytes(
          [0x49, 0x44, 0x33, 0],
          200,
          headers: {'content-type': 'audio/mpeg'},
        );
      });
      addTearDown(audioTransport.close);
      final speech = await NewApiClient(provider)
          .audio(audioTransport, 'grok-voice')
          .generate(
            AudioRequest(
              providerId: provider.id,
              modelId: 'grok-voice',
              prompt: 'Hello world',
              originalPrompt: 'Hello world',
            ),
          );
      expect(speech.bytes, [0x49, 0x44, 0x33, 0]);

      final videoTransport = MockClient((request) async {
        if (request.method == 'POST') {
          expect(request.url.toString(), 'https://sub2api.example/v1/videos');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['model'], 'sora-2');
          expect(body['size'], '1280x720');
          return _json({'id': 'vid_1', 'status': 'queued'});
        }
        expect(
          request.url.toString(),
          'https://sub2api.example/v1/videos/vid_1',
        );
        return _json({'id': 'vid_1', 'status': 'completed'});
      });
      addTearDown(videoTransport.close);
      final videoClient = NewApiClient(provider).video(videoTransport);
      final submission = await videoClient.submitNative(
        const VideoRequest(
          modelId: 'sora-2',
          prompt: 'Ocean waves',
          mode: VideoMode.text,
          resolution: '720p',
          ratio: '16:9',
          durationSeconds: 8,
        ),
        const [],
      );
      final status = await videoClient.queryNative(submission);
      expect(status.status, VideoRemoteStatus.succeeded);
    },
  );

  test(
    'parseSub2apiWorkbenchConfig and Sub2apiConnectionClient cover login, 2FA, fallback and keys',
    () async {
      final parsed = parseSub2apiWorkbenchConfig(
        '{"type":"sub2api","base_url":"https://my-site.example","api_key":"sk-workbench-1"}',
      )!;
      expect(parsed.baseUrl, 'https://my-site.example/v1');
      expect(parsed.apiKey, 'sk-workbench-1');
      expect(parseSub2apiWorkbenchConfig('not json'), isNull);

      // 403/404 on /workbench/connection falls back to {siteOrigin}/v1 and sorts keys.
      final fallbackTransport = MockClient((request) async {
        if (request.url.path == '/api/v1/workbench/connection') {
          return _json({'code': 403, 'message': 'workbench disabled'}, 403);
        }
        expect(request.url.toString(), 'https://my-site.example/api/v1/keys?page=1&page_size=50');
        expect(request.headers['Authorization'], 'Bearer $_sampleJwt');
        return _json({
          'code': 0,
          'message': 'success',
          'data': {
            'items': [
              {
                'id': 1,
                'key': 'sk-plain',
                'name': 'Plain',
                'status': 'active',
                'auto_group': false,
                'component_default': false,
              },
              {
                'id': 2,
                'key': 'sk-disabled',
                'name': 'Disabled',
                'status': 'inactive',
              },
              {
                'id': 3,
                'key': 'sk-default',
                'name': 'Default Key',
                'status': 'active',
                'auto_group': true,
                'component_default': true,
              },
            ],
          },
        });
      });
      addTearDown(fallbackTransport.close);
      final fallbackSession = await Sub2apiConnectionClient(
        httpClient: fallbackTransport,
      ).exchangeJwt(
        siteUrl: 'https://my-site.example/workbench',
        jwtToken: 'Bearer $_sampleJwt',
      );
      expect(fallbackSession.gatewayBaseUrl, 'https://my-site.example/v1');
      expect(fallbackSession.keys.map((k) => k.key), ['sk-default', 'sk-plain']);
      expect(fallbackSession.preferredKey!.key, 'sk-default');

      // Account login with 2FA challenge + key creation + 400 rejection handling.
      var rejectCreate = false;
      final authTransport = MockClient((request) async {
        if (request.url.path == '/api/v1/auth/login') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['email'], 'user@example.com');
          expect(body['password'], 'secret-pass');
          return _json({
            'code': 0,
            'data': {
              'requires_2fa': true,
              'temp_token': 'tmp-2fa-token',
              'user_email_masked': 'u***@example.com',
            },
          });
        }
        if (request.url.path == '/api/v1/auth/login/2fa') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['temp_token'], 'tmp-2fa-token');
          expect(body['totp_code'], '654321');
          return _json({
            'code': 0,
            'data': {'access_token': _sampleJwt},
          });
        }
        if (request.url.path == '/api/v1/keys' && request.method == 'POST') {
          if (rejectCreate) {
            return _json({'code': 400, 'message': 'auto_group disabled'}, 400);
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body, {'name': 'Reveric', 'auto_group': true});
          return _json({
            'code': 0,
            'data': {
              'id': 9,
              'key': 'sk-created-reveric',
              'name': 'Reveric',
              'status': 'active',
              'auto_group': true,
            },
          });
        }
        throw StateError('Unexpected request: ${request.url}');
      });
      addTearDown(authTransport.close);
      final authClient = Sub2apiConnectionClient(httpClient: authTransport);

      await expectLater(
        authClient.login(
          siteUrl: 'https://my-site.example',
          email: 'user@example.com',
          password: 'secret-pass',
        ),
        throwsA(
          isA<Sub2apiConnectionException>().having(
            (e) => e.kind,
            'kind',
            Sub2apiConnectionErrorKind.two_factor_required,
          ),
        ),
      );

      final jwt = await authClient.login(
        siteUrl: 'https://my-site.example',
        email: 'user@example.com',
        password: 'secret-pass',
        totpCode: '654321',
        pendingTempToken: 'tmp-2fa-token',
      );
      expect(jwt, _sampleJwt);

      final created = await authClient.createApiKey(
        siteUrl: 'https://my-site.example',
        jwtToken: jwt,
      );
      expect(created.key, 'sk-created-reveric');

      rejectCreate = true;
      await expectLater(
        authClient.createApiKey(
          siteUrl: 'https://my-site.example',
          jwtToken: jwt,
        ),
        throwsA(
          isA<Sub2apiConnectionException>().having(
            (e) => e.kind,
            'kind',
            Sub2apiConnectionErrorKind.create_key_rejected,
          ),
        ),
      );
    },
  );

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets(
      'Sub2API form handles JSON paste, JWT exchange and site login on $platform',
      (tester) async {
        await tester.binding.setSurfaceSize(
          Size(platform == TargetPlatform.android ? 380 : 920, 960),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));

        expect(providerTypePickerTypes(), contains('sub2api'));
        expect(providerTypePickerKinds('sub2api'), [
          AiModelKind.chat,
          AiModelKind.image,
          AiModelKind.video,
          AiModelKind.audio,
        ]);

        final savedSnapshots = <AiProvider>[];
        var current = _sub2apiProvider(baseUrl: '', apiKey: '');

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              _wrap(
                StatefulBuilder(
                  builder: (context, setState) {
                    return ProviderConfigForm(
                      config: current,
                      onChanged: (next) async {
                        savedSnapshots.add(next);
                        setState(() => current = next);
                      },
                      badge: const SizedBox.shrink(),
                      headerActions: const [],
                    );
                  },
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.byType(ProviderOverview), findsOneWidget);
            expect(find.byType(Sub2apiConnectionSection), findsOneWidget);

            // 1. Pasting workbench JSON directly into Base URL unpacks both fields.
            final baseUrlInput = find.descendant(
              of: find.widgetWithText(RevericTextField, 'Base URL'),
              matching: find.byType(EditableText),
            );
            await tester.enterText(
              baseUrlInput,
              '{"type":"sub2api","base_url":"https://hub.example","api_key":"sk-from-json"}',
            );
            await tester.pumpAndSettle();
            expect(current.baseUrl, 'https://hub.example/v1');
            expect(current.apiKey, 'sk-from-json');

            // 2. Entering a raw JWT into API Key does not persist JWT and exchanges cleanly.
            final apiKeyInput = find.descendant(
              of: find.widgetWithText(RevericTextField, 'API Key'),
              matching: find.byType(EditableText),
            );
            final countBeforeJwt = savedSnapshots.length;
            await tester.enterText(apiKeyInput, _sampleJwt);
            await tester.pumpAndSettle();
            expect(savedSnapshots.length, countBeforeJwt);
            expect(current.apiKey, 'sk-from-json');
            expect(find.byType(Sub2apiJwtNoticeBanner), findsOneWidget);

            final exchangeBtn = find.widgetWithText(
              RevericButton,
              'Exchange for API key',
            );
            await tester.ensureVisible(exchangeBtn);
            await tester.tap(exchangeBtn);
            await tester.pumpAndSettle();

            expect(current.baseUrl, 'https://gw.hub.example/v1');
            expect(current.apiKey, 'sk-exchanged-default');
            expect(current.models, ['gpt-5.4']);
            expect(current.imageModels, ['gpt-image-1']);
            expect(find.byType(Sub2apiJwtNoticeBanner), findsNothing);

            // 3. Expanding site connection panel and signing in never persists password.
            final connectToggle = find.text(
              'Connect Sub2API site to get API key',
            );
            await tester.ensureVisible(connectToggle);
            await tester.tap(connectToggle);
            await tester.pumpAndSettle();

            final accountSegment = find.text('Site Account');
            await tester.ensureVisible(accountSegment);
            await tester.tap(accountSegment);
            await tester.pumpAndSettle();

            await tester.enterText(
              find.descendant(
                of: find.widgetWithText(RevericTextField, 'Email'),
                matching: find.byType(EditableText),
              ),
              'writer@example.com',
            );
            await tester.enterText(
              find.descendant(
                of: find.widgetWithText(RevericTextField, 'Password'),
                matching: find.byType(EditableText),
              ),
              'never-persist-me',
            );
            final fetchKeysBtn = find.widgetWithText(
              RevericButton,
              'Fetch API keys',
            );
            await tester.ensureVisible(fetchKeysBtn);
            await tester.tap(fetchKeysBtn);
            await tester.pumpAndSettle();

            expect(find.text('Secondary Key'), findsOneWidget);
            final useButtons = find.widgetWithText(RevericButton, 'Use');
            expect(useButtons, findsOneWidget);
            await tester.ensureVisible(useButtons);
            await tester.tap(useButtons);
            await tester.pumpAndSettle();

            expect(current.apiKey, 'sk-secondary');
            for (final snap in savedSnapshots) {
              expect(snap.apiKey, isNot(_sampleJwt));
              expect(snap.apiKey, isNot('never-persist-me'));
              expect(jsonEncode(snap.toJson()), isNot(contains('never-persist-me')));
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          },
          () => MockClient((request) async {
            if (request.url.path == '/api/v1/auth/login') {
              return _json({
                'code': 0,
                'data': {'access_token': _sampleJwt},
              });
            }
            if (request.url.path == '/api/v1/workbench/connection') {
              return _json({
                'code': 0,
                'data': {'gateway_base_url': 'https://gw.hub.example/v1'},
              });
            }
            if (request.url.path == '/api/v1/keys') {
              return _json({
                'code': 0,
                'data': {
                  'items': [
                    {
                      'id': 1,
                      'key': 'sk-exchanged-default',
                      'name': 'Default Key',
                      'status': 'active',
                      'auto_group': true,
                      'component_default': true,
                    },
                    {
                      'id': 2,
                      'key': 'sk-secondary',
                      'name': 'Secondary Key',
                      'status': 'active',
                      'auto_group': false,
                      'component_default': false,
                    },
                  ],
                },
              });
            }
            if (request.url.path == '/v1/models') {
              return _json({
                'object': 'list',
                'data': [
                  {'id': 'gpt-5.4', 'object': 'model'},
                  {'id': 'gpt-image-1', 'object': 'model'},
                ],
              });
            }
            throw StateError('Unexpected URL: ${request.url}');
          }),
        );
      },
      variant: TargetPlatformVariant.only(platform),
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }

  test(
    'parseSub2apiConnectUri and redeemLaunchTicket validate schemes, tickets and errors',
    () async {
      final ticketHex = 'a1b2c3d4' * 8;
      final primary = parseSub2apiConnectUri(
        Uri.parse(
          'ai.reveric://sub2api/connect?origin=https%3A%2F%2Fhub.example%2Fworkbench&ticket=$ticketHex',
        ),
      );
      expect(primary, isA<Sub2apiTicketConnectIntent>());
      expect(
        (primary as Sub2apiTicketConnectIntent).siteOrigin,
        'https://hub.example',
      );
      expect(primary.ticket, ticketHex);

      final alias = parseSub2apiConnectUri(
        Uri.parse(
          'reveric://sub2api/connect?origin=https%3A%2F%2Fhub.example&ticket=$ticketHex&name=MyHub',
        ),
      );
      expect(alias, isA<Sub2apiTicketConnectIntent>());
      expect((alias as Sub2apiTicketConnectIntent).name, 'MyHub');

      final direct = parseSub2apiConnectUri(
        Uri.parse(
          'ai.reveric://sub2api/connect?base_url=https%3A%2F%2Fhub.example&api_key=sk-direct-123&name=DirectHub',
        ),
      );
      expect(direct, isA<Sub2apiDirectConnectIntent>());
      expect(
        (direct as Sub2apiDirectConnectIntent).gatewayBaseUrl,
        'https://hub.example/v1',
      );
      expect(direct.apiKey, 'sk-direct-123');
      expect(direct.name, 'DirectHub');

      // 拒绝非法协议、过短票据或误把原始 JWT 当直传密钥
      expect(
        parseSub2apiConnectUri(
          Uri.parse('https://hub.example/sub2api/connect?ticket=$ticketHex'),
        ),
        isNull,
      );
      expect(
        parseSub2apiConnectUri(
          Uri.parse(
            'ai.reveric://sub2api/connect?origin=https%3A%2F%2Fhub.example&ticket=short',
          ),
        ),
        isNull,
      );
      expect(
        parseSub2apiConnectUri(
          Uri.parse(
            'ai.reveric://sub2api/connect?base_url=https%3A%2F%2Fhub.example&api_key=$_sampleJwt',
          ),
        ),
        isNull,
      );

      var redeemCalls = 0;
      final client = Sub2apiConnectionClient(
        httpClient: MockClient((request) async {
          expect(request.method, 'POST');
          expect(
            request.url.toString(),
            'https://hub.example/api/v1/workbench/redeem-ticket',
          );
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          redeemCalls++;
          if (redeemCalls == 1) {
            expect(body['ticket'], ticketHex);
            return _json({
              'code': 0,
              'message': 'success',
              'data': {
                'site_name': 'Matrix Hub',
                'site_origin': 'https://hub.example',
                'gateway_base_url': 'https://gw.hub.example',
                'api_key': 'sk-redeemed-key-001',
                'key_name': 'Reveric Default',
                'auto_group': true,
                'component_default': true,
              },
            });
          }
          return _json({
            'code': 41001,
            'message': 'ticket already redeemed',
          }, 410);
        }),
      );

      final redeemed = await client.redeemLaunchTicket(
        siteOrigin: 'https://hub.example/workbench',
        ticket: ticketHex,
      );
      expect(redeemed.siteName, 'Matrix Hub');
      expect(redeemed.siteOrigin, 'https://hub.example');
      expect(redeemed.gatewayBaseUrl, 'https://gw.hub.example/v1');
      expect(redeemed.apiKey, 'sk-redeemed-key-001');
      expect(redeemed.keyName, 'Reveric Default');
      expect(redeemed.autoGroup, isTrue);
      expect(redeemed.componentDefault, isTrue);

      await expectLater(
        () => client.redeemLaunchTicket(
          siteOrigin: 'https://hub.example',
          ticket: ticketHex,
        ),
        throwsA(
          isA<Sub2apiConnectionException>().having(
            (e) => e.kind,
            'kind',
            Sub2apiConnectionErrorKind.ticket_expired,
          ),
        ),
      );
    },
  );

  testWidgets(
    'Sub2apiDeepLinkHost redeems launch ticket, syncs multimodal models, sets first default chat model and updates in place on reconnect',
    (tester) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final linkStream = StreamController<Uri>.broadcast();
      final ticket1 = '11223344' * 8;
      final ticket2 = '55667788' * 8;
      final expiredTicket = 'deadbeef' * 8;
      final router = AppDeepLinkRouter(
        getInitialLink: () async => Uri.parse(
          'ai.reveric://sub2api/connect?origin=https%3A%2F%2Fhub.example&ticket=$ticket1',
        ),
        uriLinkStream: linkStream.stream,
      );
      addTearDown(() async {
        await router.dispose();
        await linkStream.close();
      });

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/v1/workbench/redeem-ticket') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final ticket = body['ticket'] as String?;
          if (ticket == ticket1) {
            return _json({
              'code': 0,
              'data': {
                'site_name': 'Acme Sub2API',
                'site_origin': 'https://hub.example',
                'gateway_base_url': 'https://gw.hub.example/v1',
                'api_key': 'sk-ticket-first',
                'key_name': 'Workbench 1',
                'auto_group': true,
                'component_default': true,
              },
            });
          }
          if (ticket == ticket2) {
            return _json({
              'code': 0,
              'data': {
                'site_name': 'Acme Sub2API',
                'site_origin': 'https://hub.example',
                'gateway_base_url': 'https://gw.hub.example',
                'api_key': 'sk-ticket-second',
                'key_name': 'Workbench 2',
                'auto_group': true,
                'component_default': true,
              },
            });
          }
          return _json({'code': 400, 'message': 'ticket expired'}, 410);
        }
        if (request.url.path == '/v1/models') {
          final auth = request.headers['authorization'] ?? '';
          if (auth == 'Bearer sk-ticket-first') {
            return _json({
              'object': 'list',
              'data': [
                {'id': 'gpt-5.4', 'object': 'model'},
                {'id': 'claude-sonnet-4-6', 'object': 'model'},
                {'id': 'gpt-image-1', 'object': 'model'},
                {'id': 'sora-2', 'object': 'model'},
                {'id': 'grok-voice', 'object': 'model'},
              ],
            });
          }
          return _json({
            'object': 'list',
            'data': [
              {'id': 'gemini-2.5-pro', 'object': 'model'},
              {'id': 'gpt-5.4', 'object': 'model'},
            ],
          });
        }
        throw StateError('Unexpected URL: ${request.url}');
      });

      final fakeSettings = _InMemoryAppSettingsNotifier();
      await router.ensureInitialized();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsNotifierProvider.overrideWith(() => fakeSettings),
          ],
          child: EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
            path: 'assets/translations',
            assetLoader: const MergingAssetLoader(),
            startLocale: const Locale('en'),
            fallbackLocale: const Locale('en'),
            child: Builder(
              builder: (ctx) => RevericTheme(
                data: RevericThemeData.classic,
                child: MaterialApp(
                  navigatorKey: navigatorKey,
                  locale: ctx.locale,
                  supportedLocales: ctx.supportedLocales,
                  localizationsDelegates: ctx.localizationDelegates,
                  theme: RevericThemeData.classic.toThemeData(),
                  home: Scaffold(
                    body: Stack(
                      children: [
                        const Text('Home Ready'),
                        Sub2apiDeepLinkHost(
                          navigatorKey: navigatorKey,
                          settingsReady: true,
                          router: router,
                          httpClient: mockHttp,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) 冷启动票据自动新建 Sub2API 供应商、启用四模态模型并将首个对话模型设为默认
      final afterFirst = fakeSettings.current.aiSettings;
      final sub2Providers = afterFirst.providers
          .where((p) => p.type == 'sub2api')
          .toList();
      expect(sub2Providers, hasLength(1));
      final created = sub2Providers.single;
      expect(created.name, 'Acme Sub2API');
      expect(created.enabled, isTrue);
      expect(created.baseUrl, 'https://gw.hub.example/v1');
      expect(created.apiKey, 'sk-ticket-first');
      expect(created.availableModels, ['claude-sonnet-4-6', 'gpt-5.4']);
      expect(created.availableImageModels, ['gpt-image-1']);
      expect(created.availableVideoModels, ['sora-2']);
      expect(created.availableAudioModels, ['grok-voice']);
      expect(afterFirst.defaultChatModelId, '${created.id}::claude-sonnet-4-6');
      expect(
        find.text('Connected to Acme Sub2API and synced 5 models.'),
        findsOneWidget,
      );

      ScaffoldMessenger.of(navigatorKey.currentContext!).clearSnackBars();
      await tester.pumpAndSettle();

      // 2) 通过兼容别名 reveric:// 再次接入同一网关：就地更新同一供应商，不重复创建，保留已有默认对话模型
      linkStream.add(
        Uri.parse(
          'reveric://sub2api/connect?origin=https%3A%2F%2Fhub.example&ticket=$ticket2',
        ),
      );
      await tester.pumpAndSettle();

      final afterSecond = fakeSettings.current.aiSettings;
      final updatedProviders = afterSecond.providers
          .where((p) => p.type == 'sub2api')
          .toList();
      expect(updatedProviders, hasLength(1));
      expect(updatedProviders.single.id, created.id);
      expect(updatedProviders.single.apiKey, 'sk-ticket-second');
      expect(
        updatedProviders.single.availableModels,
        containsAll(['gemini-2.5-pro', 'gpt-5.4', 'claude-sonnet-4-6']),
      );
      expect(
        afterSecond.defaultChatModelId,
        '${created.id}::claude-sonnet-4-6',
      );

      ScaffoldMessenger.of(navigatorKey.currentContext!).clearSnackBars();
      await tester.pumpAndSettle();

      // 3) 过期票据弹出清晰错误提示且不破坏已保存配置
      linkStream.add(
        Uri.parse(
          'ai.reveric://sub2api/connect?origin=https%3A%2F%2Fhub.example&ticket=$expiredTicket',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This one-time connection ticket has expired or was already used. Click Connect in Sub2API Workbench again.',
        ),
        findsOneWidget,
      );
      expect(
        fakeSettings.current.aiSettings
            .findConfigById(created.id)!
            .apiKey,
        'sk-ticket-second',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}

class _InMemoryAppSettingsNotifier extends AppSettingsNotifier {
  AppSettings current = AppSettings(
    theme: AppTheme.classic,
    themeMode: AppThemeMode.light,
    language: 'en',
    aiSettings: AiSettings.defaults(),
  );

  @override
  Future<AppSettings> build() async => current;

  @override
  Future<String> addCustomProvider(AiProvider config) async {
    current = current.copyWith(
      aiSettings: current.aiSettings.addCustomConfig(config),
    );
    state = AsyncData(current);
    return config.id;
  }

  @override
  Future<void> setAiProviderConfig(AiProvider config) async {
    current = current.copyWith(
      aiSettings: current.aiSettings.updateConfig(config),
    );
    state = AsyncData(current);
  }

  @override
  Future<void> setDefaultAiModelForKind(
    AiModelKind kind,
    String? optionId,
  ) async {
    current = current.copyWith(
      aiSettings: current.aiSettings.setDefaultOptionId(kind, optionId),
    );
    state = AsyncData(current);
  }
}
