// 职责: 验证 Sub2API 标准模型分桶、媒体协议、JWT 与站点账号取钥及跨平台设置面板交互。
// 关联文件:
//   lib/shared/services/ai/sub2api_connection.dart
//   lib/shared/services/ai/new_api.dart
//   lib/shared/widgets/settings/sub2api_connection_section.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/i18n.md
//   .agents/rules/testing.md

import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/components/reveric_text_field.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/image.dart';
import 'package:reveric/shared/services/ai/new_api.dart';
import 'package:reveric/shared/services/ai/sub2api_connection.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/widgets/settings/provider_config_panel.dart';
import 'package:reveric/shared/widgets/settings/provider_overview.dart';
import 'package:reveric/shared/widgets/settings/provider_type_picker.dart';
import 'package:reveric/shared/widgets/settings/sub2api_connection_section.dart';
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
}
