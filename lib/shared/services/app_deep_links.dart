// 职责: 统一监听与分发跨平台自定义协议深链（AppLinks、命令行冷启动参数及单实例 IPC 转发）。
// 关联文件:
//   lib/main.dart
//   lib/shared/services/single_instance_service.dart
//   lib/shared/services/mcp/oauth/callback.dart
//   lib/shared/services/ai/sub2api_connection.dart
//   lib/shared/widgets/settings/sub2api_deep_link_host.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/error-handling.md

import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';

import '../logger/app_logger.dart';
import 'single_instance_service.dart';

final _log = AppLogger.forModule('AppDeepLinks');

/// 判断是否为 Sub2API 工作台一键接入深链（`ai.reveric://sub2api/connect` 或 `reveric://sub2api/connect`）。
bool isSub2apiConnectDeepLink(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (!SingleInstanceService.supportedDeepLinkSchemes.contains(scheme)) {
    return false;
  }
  if (uri.host.toLowerCase() != 'sub2api' ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty) {
    return false;
  }
  final path = uri.path;
  return path == '/connect' || path == '/connect/';
}

/// 判断是否为移动端 MCP OAuth 回调深链（`ai.reveric://mcp/oauth/callback`）。
bool isMcpOAuthCallbackDeepLink(Uri uri) {
  return uri.scheme.toLowerCase() == 'ai.reveric' &&
      uri.host.toLowerCase() == 'mcp' &&
      uri.path == '/oauth/callback' &&
      !uri.hasPort &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;
}

/// 全局唯一的 `AppLinks` 与 IPC 深链路由器，避免多个模块重复订阅原生事件流导致丢包或冲突。
class AppDeepLinkRouter {
  AppDeepLinkRouter({
    this.getInitialLink,
    this.uriLinkStream,
    this.bindSingleInstance = false,
  });

  static final AppDeepLinkRouter instance = AppDeepLinkRouter(
    bindSingleInstance: true,
  );

  final Future<Uri?> Function()? getInitialLink;
  final Stream<Uri>? uriLinkStream;
  final bool bindSingleInstance;

  final StreamController<Uri> _mcpOAuthController =
      StreamController<Uri>.broadcast();
  final List<void Function(Uri uri)> _sub2apiListeners =
      <void Function(Uri uri)>[];
  final List<Uri> _pendingSub2apiUris = <Uri>[];

  Uri? _initialMcpOAuthUri;
  String? _ingestedColdStartUri;
  Future<void>? _initializing;
  StreamSubscription<Uri>? _appLinksSubscription;

  Stream<Uri> get mcpOAuthStream => _mcpOAuthController.stream;

  /// 记录第一实例冷启动时从命令行参数解析到的深链，并与 `AppLinks.getInitialLink()` 去重。
  void ingestColdStartUri(Uri? uri) {
    final sanitized = SingleInstanceService.sanitizeDeepLinkUri(uri);
    if (sanitized == null) {
      return;
    }
    _ingestedColdStartUri = sanitized.toString();
    dispatch(sanitized, isInitial: true);
  }

  /// 初始化原生 `AppLinks` 订阅与单实例 IPC 回调；多次调用幂等共享同一初始化过程。
  Future<void> ensureInitialized() {
    return _initializing ??= _initialize();
  }

  Future<void> _initialize() async {
    if (bindSingleInstance) {
      SingleInstanceService.onDeepLink = dispatch;
    }
    try {
      final AppLinks? appLinks =
          (getInitialLink == null && uriLinkStream == null) ? AppLinks() : null;
      final stream = uriLinkStream ?? appLinks?.uriLinkStream;
      if (stream != null) {
        _appLinksSubscription = stream.listen(
          dispatch,
          onError: (Object error, StackTrace stackTrace) {
            _log.warning('AppLinks stream error type=${error.runtimeType}');
          },
        );
      }
      final initialGetter = getInitialLink ?? appLinks?.getInitialLink;
      if (initialGetter != null) {
        final initial = await initialGetter();
        final sanitized = SingleInstanceService.sanitizeDeepLinkUri(initial);
        if (sanitized != null &&
            sanitized.toString() != _ingestedColdStartUri) {
          _ingestedColdStartUri = sanitized.toString();
          dispatch(sanitized, isInitial: true);
        }
      }
    } on MissingPluginException {
      _log.debug('AppLinks plugin unavailable in current environment.');
    } on UnsupportedError {
      _log.debug('AppLinks unsupported on current platform.');
    } catch (error) {
      _log.warning('AppLinks initialization skipped type=${error.runtimeType}');
    }
  }

  /// 分发任意到达的深链；路径参数外的所有凭据与票据在日志中脱敏。
  void dispatch(Uri uri, {bool isInitial = false}) {
    final sanitized = SingleInstanceService.sanitizeDeepLinkUri(uri);
    if (sanitized == null) {
      return;
    }
    _log.info(
      'Received deep link target=${sanitized.scheme}://${sanitized.host}${sanitized.path} initial=$isInitial',
    );
    if (isMcpOAuthCallbackDeepLink(sanitized)) {
      if (_mcpOAuthController.hasListener) {
        _mcpOAuthController.add(sanitized);
      } else if (isInitial) {
        _initialMcpOAuthUri = sanitized;
      }
      return;
    }
    if (isSub2apiConnectDeepLink(sanitized)) {
      if (_sub2apiListeners.isEmpty) {
        if (_pendingSub2apiUris.isEmpty ||
            _pendingSub2apiUris.last != sanitized) {
          _pendingSub2apiUris.add(sanitized);
        }
        return;
      }
      final listeners = List<void Function(Uri uri)>.of(_sub2apiListeners);
      for (final listener in listeners) {
        listener(sanitized);
      }
    }
  }

  /// 取出尚未被 MCP OAuth 服务消费的冷启动回调深链。
  Uri? takeInitialMcpOAuthUri() {
    final value = _initialMcpOAuthUri;
    _initialMcpOAuthUri = null;
    return value;
  }

  /// 订阅 Sub2API 一键接入深链；订阅前已到达的冷启动深链会立即按序回放一次。
  void Function() listenSub2apiConnect(void Function(Uri uri) listener) {
    _sub2apiListeners.add(listener);
    if (_pendingSub2apiUris.isNotEmpty) {
      final pending = List<Uri>.of(_pendingSub2apiUris);
      _pendingSub2apiUris.clear();
      scheduleMicrotask(() {
        if (!_sub2apiListeners.contains(listener)) {
          _pendingSub2apiUris.insertAll(0, pending);
          return;
        }
        for (final uri in pending) {
          listener(uri);
        }
      });
    }
    return () {
      _sub2apiListeners.remove(listener);
    };
  }

  Future<void> dispose() async {
    await _appLinksSubscription?.cancel();
    _appLinksSubscription = null;
    _sub2apiListeners.clear();
    _pendingSub2apiUris.clear();
    _initialMcpOAuthUri = null;
    _ingestedColdStartUri = null;
    _initializing = null;
    await _mcpOAuthController.close();
  }
}
