// 职责: 解析 Sub2API 接入配置、深链与登录令牌，并调用站点接口兑换一次性票据或换取网关地址与 API 密钥。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/services/app_deep_links.dart
//   lib/shared/services/ai/new_api.dart
//   lib/shared/services/ai/sub2api_connect_orchestrator.dart
//   lib/shared/widgets/settings/sub2api_connection_section.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/enum-naming.md
//   .agents/rules/error-handling.md

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../app_deep_links.dart';

final _log = AppLogger.forModule('Sub2apiConnection');

final RegExp _ticketPattern = RegExp(r'^[A-Za-z0-9_-]{16,256}$');

enum Sub2apiConnectionErrorKind {
  invalid_site_url,
  invalid_deep_link,
  invalid_credentials,
  two_factor_required,
  invalid_two_factor_code,
  captcha_required,
  auth_failed,
  ticket_expired,
  create_key_rejected,
  rate_limited,
  network_error,
  server_error,
}

class Sub2apiConnectionException implements Exception {
  const Sub2apiConnectionException(
    this.kind, {
    this.statusCode,
    this.tempToken,
    this.maskedEmail,
    this.diagnostic,
  });

  final Sub2apiConnectionErrorKind kind;
  final int? statusCode;
  final String? tempToken;
  final String? maskedEmail;
  final String? diagnostic;

  @override
  String toString() =>
      'Sub2apiConnectionException(kind=${kind.name}, status=$statusCode)';
}

class Sub2apiWorkbenchConfig {
  const Sub2apiWorkbenchConfig({this.baseUrl, this.apiKey, this.name});

  final String? baseUrl;
  final String? apiKey;
  final String? name;
}

class Sub2apiApiKeyItem {
  const Sub2apiApiKeyItem({
    required this.id,
    required this.key,
    required this.name,
    required this.status,
    required this.autoGroup,
    required this.componentDefault,
  });

  final String id;
  final String key;
  final String name;
  final String status;
  final bool autoGroup;
  final bool componentDefault;

  bool get isActive =>
      (status.isEmpty || status.toLowerCase() == 'active') &&
      key.trim().isNotEmpty;

  String get maskedKey {
    final trimmed = key.trim();
    if (trimmed.length <= 12) {
      return trimmed;
    }
    return '${trimmed.substring(0, 7)}...${trimmed.substring(trimmed.length - 4)}';
  }

  factory Sub2apiApiKeyItem.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    return Sub2apiApiKeyItem(
      id: rawId?.toString() ?? '',
      key: (json['key'] as String? ?? '').trim(),
      name: (json['name'] as String? ?? '').trim(),
      status: (json['status'] as String? ?? 'active').trim(),
      autoGroup: json['auto_group'] == true || json['autoGroup'] == true,
      componentDefault:
          json['component_default'] == true || json['componentDefault'] == true,
    );
  }
}

class Sub2apiSiteSession {
  const Sub2apiSiteSession({
    required this.siteOrigin,
    required this.gatewayBaseUrl,
    required this.jwtToken,
    required this.keys,
  });

  final String siteOrigin;
  final String gatewayBaseUrl;
  final String jwtToken;
  final List<Sub2apiApiKeyItem> keys;

  /// 按「组件默认令牌 → 自动分组 → 创建顺序」选出最适合直接填入的密钥。
  Sub2apiApiKeyItem? get preferredKey {
    for (final item in keys) {
      if (item.componentDefault) {
        return item;
      }
    }
    for (final item in keys) {
      if (item.autoGroup) {
        return item;
      }
    }
    return keys.isEmpty ? null : keys.first;
  }
}

/// 一次性深链票据兑换结果。
class Sub2apiRedeemedTicket {
  const Sub2apiRedeemedTicket({
    required this.siteName,
    required this.siteOrigin,
    required this.gatewayBaseUrl,
    required this.apiKey,
    required this.keyName,
    required this.autoGroup,
    required this.componentDefault,
  });

  final String siteName;
  final String siteOrigin;
  final String gatewayBaseUrl;
  final String apiKey;
  final String keyName;
  final bool autoGroup;
  final bool componentDefault;
}

/// Sub2API 深链解析结果：一次性票据兑换或离线直传参数。
sealed class Sub2apiConnectIntent {
  const Sub2apiConnectIntent({this.name});

  final String? name;
}

final class Sub2apiTicketConnectIntent extends Sub2apiConnectIntent {
  const Sub2apiTicketConnectIntent({
    required this.siteOrigin,
    required this.ticket,
    super.name,
  });

  final String siteOrigin;
  final String ticket;
}

final class Sub2apiDirectConnectIntent extends Sub2apiConnectIntent {
  const Sub2apiDirectConnectIntent({
    required this.gatewayBaseUrl,
    required this.apiKey,
    super.name,
  });

  final String gatewayBaseUrl;
  final String apiKey;
}

/// 解析 `ai.reveric://sub2api/connect` 或 `reveric://sub2api/connect` 深链参数。
Sub2apiConnectIntent? parseSub2apiConnectUri(Uri uri) {
  if (!isSub2apiConnectDeepLink(uri)) {
    return null;
  }
  final params = uri.queryParameters;
  final rawName = params['name']?.trim();
  final name = (rawName != null && rawName.isNotEmpty) ? rawName : null;

  final rawTicket = params['ticket']?.trim() ?? '';
  if (rawTicket.isNotEmpty) {
    if (!_ticketPattern.hasMatch(rawTicket)) {
      return null;
    }
    final rawOrigin =
        (params['origin'] ?? params['site_origin'] ?? params['site'] ?? '')
            .trim();
    final origin = sub2apiSiteOrigin(rawOrigin);
    if (origin == null) {
      return null;
    }
    return Sub2apiTicketConnectIntent(
      siteOrigin: origin,
      ticket: rawTicket,
      name: name,
    );
  }

  final rawBaseUrl =
      (params['base_url'] ??
              params['baseUrl'] ??
              params['gateway_base_url'] ??
              params['origin'] ??
              '')
          .trim();
  final rawApiKey =
      (params['api_key'] ?? params['apiKey'] ?? params['key'] ?? '').trim();
  if (rawBaseUrl.isEmpty ||
      rawApiKey.isEmpty ||
      isSub2apiJwtToken(rawApiKey) ||
      RegExp(r'\s').hasMatch(rawApiKey) ||
      sub2apiSiteOrigin(rawBaseUrl) == null) {
    return null;
  }
  return Sub2apiDirectConnectIntent(
    gatewayBaseUrl: sub2apiGatewayBaseUrl(rawBaseUrl),
    apiKey: rawApiKey,
    name: name,
  );
}

/// 去掉可能的 `Bearer ` 前缀与首尾空白，保留裸 JWT 字符串。
String normalizeSub2apiJwtToken(String raw) {
  final trimmed = raw.trim();
  if (trimmed.toLowerCase().startsWith('bearer ')) {
    return trimmed.substring(7).trim();
  }
  return trimmed;
}

/// 解析从 Sub2API `/workbench` 页面复制的一键接入 JSON 配置。
Sub2apiWorkbenchConfig? parseSub2apiWorkbenchConfig(String raw) {
  var text = raw.trim();
  if (text.startsWith('```')) {
    text = text
        .replaceFirst(RegExp(r'^```[a-zA-Z0-9_-]*\s*'), '')
        .replaceFirst(RegExp(r'\s*```$'), '')
        .trim();
  }
  if (!text.startsWith('{') || !text.endsWith('}')) {
    return null;
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) {
    return null;
  }
  final typeValue = decoded['type']?.toString().trim().toLowerCase();
  if (typeValue != null &&
      typeValue.isNotEmpty &&
      typeValue != 'sub2api' &&
      typeValue != 'openai_compatible' &&
      typeValue != 'openai') {
    return null;
  }
  final rawUrl = (decoded['base_url'] ??
          decoded['baseUrl'] ??
          decoded['gateway_base_url'] ??
          decoded['gatewayBaseUrl'] ??
          decoded['url'])
      ?.toString()
      .trim();
  final rawKey =
      (decoded['api_key'] ?? decoded['apiKey'] ?? decoded['key'])
          ?.toString()
          .trim();
  final rawName = decoded['name']?.toString().trim();

  String? normalizedUrl;
  if (rawUrl != null && rawUrl.isNotEmpty) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    normalizedUrl = sub2apiGatewayBaseUrl(rawUrl);
  }
  final normalizedKey =
      rawKey != null && rawKey.isNotEmpty ? rawKey : null;
  if (normalizedUrl == null && normalizedKey == null) {
    return null;
  }
  if (typeValue != 'sub2api' &&
      (normalizedUrl == null || normalizedKey == null)) {
    return null;
  }
  return Sub2apiWorkbenchConfig(
    baseUrl: normalizedUrl,
    apiKey: normalizedKey,
    name: rawName != null && rawName.isNotEmpty ? rawName : null,
  );
}

/// 从网关地址、站点首页或 `/workbench` 地址提取站点根路径（不含 `/v1` 与末尾斜杠）。
String? sub2apiSiteOrigin(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  var path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  path = path.replaceFirst(
    RegExp(r'/api/v1(?:/.*)?$'),
    '',
  );
  path = path.replaceFirst(
    RegExp(r'/(?:workbench(?:/connection)?|keys|dashboard|login|console|admin)$'),
    '',
  );
  path = path.replaceFirst(
    RegExp(
      r'/v1(?:beta)?(?:/(?:chat/completions|completions|responses|messages|models|embeddings|images/generations|images/edits|audio/speech|videos))?$',
    ),
    '',
  );
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: path,
  ).toString().replaceFirst(RegExp(r'/+$'), '');
}

class Sub2apiConnectionClient {
  Sub2apiConnectionClient({
    this.provider,
    this.httpClient,
    this.timeout = const Duration(seconds: 20),
  });

  final AiProvider? provider;
  final http.Client? httpClient;
  final Duration timeout;

  String _requireSiteOrigin(String siteUrl) {
    final origin = sub2apiSiteOrigin(siteUrl);
    if (origin == null) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.invalid_site_url,
      );
    }
    return origin;
  }

  /// 使用邮箱与密码（及可选两步验证码）登录 Sub2API 换取短期访问 JWT。
  Future<String> login({
    required String siteUrl,
    required String email,
    required String password,
    String? totpCode,
    String? pendingTempToken,
  }) async {
    final origin = _requireSiteOrigin(siteUrl);
    final cleanTotp = totpCode?.trim() ?? '';
    if (pendingTempToken != null &&
        pendingTempToken.isNotEmpty &&
        cleanTotp.isNotEmpty) {
      return _verifyTwoFactor(
        origin: origin,
        tempToken: pendingTempToken,
        totpCode: cleanTotp,
      );
    }

    final response = await _sendJson(
      method: 'POST',
      uri: Uri.parse('$origin/api/v1/auth/login'),
      body: {
        'email': email.trim(),
        'password': password,
        if (cleanTotp.isNotEmpty) 'totp_code': cleanTotp,
      },
      secrets: [password, if (cleanTotp.isNotEmpty) cleanTotp],
    );
    final payload = _unwrapEnvelope(
      response,
      authContext: true,
      secrets: [password, if (cleanTotp.isNotEmpty) cleanTotp],
    );
    if (payload['requires_2fa'] == true) {
      final tempToken = (payload['temp_token'] as String? ?? '').trim();
      final masked = payload['user_email_masked'] as String?;
      if (cleanTotp.isNotEmpty && tempToken.isNotEmpty) {
        return _verifyTwoFactor(
          origin: origin,
          tempToken: tempToken,
          totpCode: cleanTotp,
        );
      }
      throw Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.two_factor_required,
        tempToken: tempToken.isEmpty ? null : tempToken,
        maskedEmail: masked,
      );
    }
    final token = (payload['access_token'] ?? payload['token'])
        ?.toString()
        .trim();
    if (token == null || token.isEmpty) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.server_error,
      );
    }
    return token;
  }

  Future<String> _verifyTwoFactor({
    required String origin,
    required String tempToken,
    required String totpCode,
  }) async {
    final response = await _sendJson(
      method: 'POST',
      uri: Uri.parse('$origin/api/v1/auth/login/2fa'),
      body: {
        'temp_token': tempToken,
        'totp_code': totpCode,
      },
      secrets: [tempToken, totpCode],
    );
    if (response.statusCode == 400 || response.statusCode == 401) {
      throw Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.invalid_two_factor_code,
        statusCode: response.statusCode,
      );
    }
    final payload = _unwrapEnvelope(
      response,
      twoFactorContext: true,
      secrets: [tempToken, totpCode],
    );
    final token = (payload['access_token'] ?? payload['token'])
        ?.toString()
        .trim();
    if (token == null || token.isEmpty) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.invalid_two_factor_code,
      );
    }
    return token;
  }

  /// 读取站点工作台网关地址；当管理员未开启工作台返回 403/404 时回退 `{siteOrigin}/v1`。
  Future<String> fetchGatewayBaseUrl({
    required String siteUrl,
    required String jwtToken,
  }) async {
    final origin = _requireSiteOrigin(siteUrl);
    final jwt = normalizeSub2apiJwtToken(jwtToken);
    if (jwt.isEmpty) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.auth_failed,
      );
    }
    final response = await _sendJson(
      method: 'GET',
      uri: Uri.parse('$origin/api/v1/workbench/connection'),
      bearerToken: jwt,
      secrets: [jwt],
    );
    if (response.statusCode == 401) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.auth_failed,
        statusCode: 401,
      );
    }
    if (response.statusCode == 403 || response.statusCode == 404) {
      return sub2apiGatewayBaseUrl(origin);
    }
    if (response.statusCode != 200) {
      return sub2apiGatewayBaseUrl(origin);
    }
    try {
      final payload = _unwrapEnvelope(response, secrets: [jwt]);
      final gateway =
          (payload['gateway_base_url'] ?? payload['gatewayBaseUrl'])
              ?.toString()
              .trim();
      if (gateway != null && gateway.isNotEmpty) {
        final parsed = Uri.tryParse(gateway);
        if (parsed != null &&
            {'http', 'https'}.contains(parsed.scheme) &&
            parsed.host.isNotEmpty) {
          return sub2apiGatewayBaseUrl(gateway);
        }
      }
    } on Sub2apiConnectionException catch (error) {
      if (error.kind == Sub2apiConnectionErrorKind.auth_failed) {
        rethrow;
      }
    }
    return sub2apiGatewayBaseUrl(origin);
  }

  /// 列出当前用户可用的活跃 `sk-...` API 密钥。
  Future<List<Sub2apiApiKeyItem>> listApiKeys({
    required String siteUrl,
    required String jwtToken,
  }) async {
    final origin = _requireSiteOrigin(siteUrl);
    final jwt = normalizeSub2apiJwtToken(jwtToken);
    if (jwt.isEmpty) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.auth_failed,
      );
    }
    final response = await _sendJson(
      method: 'GET',
      uri: Uri.parse('$origin/api/v1/keys?page=1&page_size=50'),
      bearerToken: jwt,
      secrets: [jwt],
    );
    final payload = _unwrapEnvelope(response, secrets: [jwt]);
    final rawItems = payload['items'] ?? payload['list'] ?? payload['data'];
    final itemsList = rawItems is List ? rawItems : const <Object?>[];
    final active = <Sub2apiApiKeyItem>[];
    for (final raw in itemsList) {
      if (raw is Map<String, dynamic>) {
        final item = Sub2apiApiKeyItem.fromJson(raw);
        if (item.isActive) {
          active.add(item);
        }
      } else if (raw is Map) {
        final item = Sub2apiApiKeyItem.fromJson(Map<String, dynamic>.from(raw));
        if (item.isActive) {
          active.add(item);
        }
      }
    }
    active.sort((a, b) {
      if (a.componentDefault != b.componentDefault) {
        return a.componentDefault ? -1 : 1;
      }
      if (a.autoGroup != b.autoGroup) {
        return a.autoGroup ? -1 : 1;
      }
      return 0;
    });
    return active;
  }

  /// 一键新建 Reveric 专用自动分组 API 密钥。
  Future<Sub2apiApiKeyItem> createApiKey({
    required String siteUrl,
    required String jwtToken,
    String name = 'Reveric',
    bool autoGroup = true,
  }) async {
    final origin = _requireSiteOrigin(siteUrl);
    final jwt = normalizeSub2apiJwtToken(jwtToken);
    if (jwt.isEmpty) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.auth_failed,
      );
    }
    final response = await _sendJson(
      method: 'POST',
      uri: Uri.parse('$origin/api/v1/keys'),
      bearerToken: jwt,
      body: {'name': name, 'auto_group': autoGroup},
      secrets: [jwt],
    );
    if (response.statusCode == 400 || response.statusCode == 422) {
      throw Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.create_key_rejected,
        statusCode: response.statusCode,
      );
    }
    final payload = _unwrapEnvelope(
      response,
      createKeyContext: true,
      secrets: [jwt],
    );
    final created = Sub2apiApiKeyItem.fromJson(payload);
    if (created.key.isEmpty) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.server_error,
      );
    }
    return created;
  }

  /// 用 JWT 一次性完成网关地址识别与可用密钥拉取。
  Future<Sub2apiSiteSession> exchangeJwt({
    required String siteUrl,
    required String jwtToken,
  }) async {
    final origin = _requireSiteOrigin(siteUrl);
    final jwt = normalizeSub2apiJwtToken(jwtToken);
    final gateway = await fetchGatewayBaseUrl(siteUrl: origin, jwtToken: jwt);
    final keys = await listApiKeys(siteUrl: origin, jwtToken: jwt);
    return Sub2apiSiteSession(
      siteOrigin: origin,
      gatewayBaseUrl: gateway,
      jwtToken: jwt,
      keys: keys,
    );
  }

  /// 用 Sub2API 工作台签发的一次性启动票据兑换网关基址与 `sk-...` 密钥。
  Future<Sub2apiRedeemedTicket> redeemLaunchTicket({
    required String siteOrigin,
    required String ticket,
  }) async {
    final origin = _requireSiteOrigin(siteOrigin);
    final trimmedTicket = ticket.trim();
    if (!_ticketPattern.hasMatch(trimmedTicket)) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.ticket_expired,
      );
    }
    final uri = Uri.parse('$origin/api/v1/workbench/redeem-ticket');
    final response = await _sendJson(
      method: 'POST',
      uri: uri,
      body: <String, dynamic>{'ticket': trimmedTicket},
      secrets: [trimmedTicket],
    );
    final payload = _unwrapEnvelope(
      response,
      redeemTicketContext: true,
      secrets: [trimmedTicket],
    );
    final apiKey =
        (payload['api_key'] ?? payload['apiKey'] ?? payload['key'])
            ?.toString()
            .trim() ??
        '';
    if (apiKey.isEmpty ||
        isSub2apiJwtToken(apiKey) ||
        RegExp(r'\s').hasMatch(apiKey)) {
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.server_error,
      );
    }
    final rawOrigin =
        (payload['site_origin'] ?? payload['siteOrigin'])?.toString().trim() ??
        '';
    final resolvedOrigin = sub2apiSiteOrigin(rawOrigin) ?? origin;
    final rawGateway =
        (payload['gateway_base_url'] ??
                payload['gatewayBaseUrl'] ??
                payload['base_url'])
            ?.toString()
            .trim() ??
        '';
    final String gatewayBaseUrl;
    if (rawGateway.isNotEmpty) {
      if (sub2apiSiteOrigin(rawGateway) == null) {
        throw const Sub2apiConnectionException(
          Sub2apiConnectionErrorKind.server_error,
        );
      }
      gatewayBaseUrl = sub2apiGatewayBaseUrl(rawGateway);
    } else {
      gatewayBaseUrl = sub2apiGatewayBaseUrl(resolvedOrigin);
    }
    return Sub2apiRedeemedTicket(
      siteName:
          (payload['site_name'] ?? payload['siteName'])?.toString().trim() ??
          '',
      siteOrigin: resolvedOrigin,
      gatewayBaseUrl: gatewayBaseUrl,
      apiKey: apiKey,
      keyName:
          (payload['key_name'] ?? payload['keyName'])?.toString().trim() ?? '',
      autoGroup: payload['auto_group'] == true || payload['autoGroup'] == true,
      componentDefault:
          payload['component_default'] == true ||
          payload['componentDefault'] == true,
    );
  }

  Future<http.Response> _sendJson({
    required String method,
    required Uri uri,
    String? bearerToken,
    Map<String, dynamic>? body,
    List<String> secrets = const [],
  }) async {
    final client = httpClient ?? provider?.createProxyClient() ?? http.Client();
    final ownsClient = httpClient == null;
    try {
      final request = http.Request(method, uri)
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      if (bearerToken != null && bearerToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $bearerToken';
      }
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final streamed = await client.send(request).timeout(timeout);
      final response = await http.Response.fromStream(streamed).timeout(timeout);
      if (_log.isDebugEnabled) {
        final redactedBody = _redact(response.body, secrets);
        _log.debug(
          '$method ${uri.origin}${uri.path} status=${response.statusCode} body=$redactedBody',
        );
      }
      return response;
    } on TimeoutException catch (error) {
      _log.warning(
        '$method ${uri.origin}${uri.path} type=${error.runtimeType} message=timeout',
      );
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.network_error,
      );
    } on SocketException catch (error) {
      _log.warning(
        '$method ${uri.origin}${uri.path} type=${error.runtimeType} message=${_redact(error.message, secrets)}',
      );
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.network_error,
      );
    } on HandshakeException catch (error) {
      _log.warning(
        '$method ${uri.origin}${uri.path} type=${error.runtimeType} message=${_redact(error.message, secrets)}',
      );
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.network_error,
      );
    } on http.ClientException catch (error) {
      _log.warning(
        '$method ${uri.origin}${uri.path} type=${error.runtimeType} message=${_redact(error.message, secrets)}',
      );
      throw const Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.network_error,
      );
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  Map<String, dynamic> _unwrapEnvelope(
    http.Response response, {
    bool authContext = false,
    bool twoFactorContext = false,
    bool createKeyContext = false,
    bool redeemTicketContext = false,
    List<String> secrets = const [],
  }) {
    final status = response.statusCode;
    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map<String, dynamic>) {
        decoded = raw;
      } else if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      } else if (raw is List) {
        decoded = {'items': raw};
      }
    } on FormatException {
      decoded = null;
    }

    final code = decoded?['code'];
    final reason = decoded?['reason']?.toString().toUpperCase() ?? '';
    final message = decoded?['message']?.toString() ?? '';
    final lowerMsg = message.toLowerCase();

    if (status != 200 || (code is num && code != 0)) {
      _log.warning(
        'Sub2API HTTP status=$status code=$code reason=$reason '
        'body=${_redact(response.body, secrets)}',
      );
      if (status == 429) {
        throw Sub2apiConnectionException(
          Sub2apiConnectionErrorKind.rate_limited,
          statusCode: status,
        );
      }
      if (reason.contains('TWO_FACTOR') || lowerMsg.contains('two-factor')) {
        throw Sub2apiConnectionException(
          Sub2apiConnectionErrorKind.two_factor_required,
          statusCode: status,
        );
      }
      if (authContext &&
          (reason.contains('CAPTCHA') ||
              reason.contains('TURNSTILE') ||
              lowerMsg.contains('captcha') ||
              lowerMsg.contains('turnstile'))) {
        throw Sub2apiConnectionException(
          Sub2apiConnectionErrorKind.captcha_required,
          statusCode: status,
        );
      }
      if (twoFactorContext && (status == 400 || status == 401 || code != 0)) {
        throw Sub2apiConnectionException(
          Sub2apiConnectionErrorKind.invalid_two_factor_code,
          statusCode: status,
        );
      }
      if (createKeyContext && (status == 400 || status == 422 || code != 0)) {
        throw Sub2apiConnectionException(
          Sub2apiConnectionErrorKind.create_key_rejected,
          statusCode: status,
        );
      }
      if (redeemTicketContext && (status >= 400 && status < 500 || code != 0)) {
        throw Sub2apiConnectionException(
          Sub2apiConnectionErrorKind.ticket_expired,
          statusCode: status,
        );
      }
      if (status == 401 || status == 403 || (authContext && status == 400)) {
        throw Sub2apiConnectionException(
          Sub2apiConnectionErrorKind.auth_failed,
          statusCode: status,
        );
      }
      throw Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.server_error,
        statusCode: status,
      );
    }

    if (decoded == null) {
      throw Sub2apiConnectionException(
        Sub2apiConnectionErrorKind.server_error,
        statusCode: status,
      );
    }
    final inner = decoded['data'];
    if (inner is Map<String, dynamic>) {
      return inner;
    }
    if (inner is Map) {
      return Map<String, dynamic>.from(inner);
    }
    if (inner is List) {
      return {'items': inner};
    }
    return decoded;
  }

  String _redact(String input, List<String> secrets) {
    var result = input;
    for (final secret in secrets) {
      if (secret.isNotEmpty) {
        result = result.replaceAll(secret, '[redacted]');
      }
    }
    result = result.replaceAll(
      RegExp(r'sk-[A-Za-z0-9_-]{8,}'),
      'sk-[redacted]',
    );
    result = result.replaceAll(
      RegExp(r'eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+'),
      'jwt-[redacted]',
    );
    return result;
  }
}
