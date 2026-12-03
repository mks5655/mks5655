
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/app_error_log.dart';
import 'error_log_cache_service.dart';
import '../config/api_config.dart';

/// 全局错误日志上报器。
///
/// 使用单例，避免应用中创建多个错误上报实例。
///
/// 注意：主 Isolate 和后台 Isolate 的静态变量相互独立，
/// 因此两个 Isolate 都需要分别设置自己的卡密凭证。
class GlobalErrorReporter {
  static final GlobalErrorReporter _instance =
      GlobalErrorReporter._internal();

  factory GlobalErrorReporter() => _instance;

  GlobalErrorReporter._internal();

  /// 当前登录用户的卡密。
  ///
  /// 未登录时为 null，错误日志只保存到本地缓存。
  String? _cardKey;

  /// 动态获取错误日志接口地址。
  ///
  /// 不要使用 final 字段缓存 ApiConfig.errorLogUrl。
  /// 因为用户切换卡密后，API 后端可能发生变化。
  String get _apiUrl => ApiConfig.errorLogUrl;

  /// 用户登录成功后调用，设置当前上报凭证。
  ///
  /// 设置凭证后，在后台异步补发本地缓存的错误日志，
  /// 不等待补发完成，避免影响登录后的页面跳转。
  Future<void> setAuthCredentials(String cardKey) async {
    final normalizedCardKey = cardKey.trim();

    if (normalizedCardKey.isEmpty) {
      clearAuthCredentials();
      return;
    }

    _cardKey = normalizedCardKey;

    // 在触发补发时取得当前服务器地址，避免后续切换服务器
    // 导致本次补发请求使用错误的地址。
    final currentApiUrl = _apiUrl;

    print(
      '[GlobalErrorReporter] 已设置上报凭证，'
      '当前接口: $currentApiUrl',
    );

    // 异步补发离线错误日志，不阻塞登录流程。
    unawaited(
      ErrorLogCacheService.flushLogsToServer(
        apiEndpoint: currentApiUrl,
        cardKey: normalizedCardKey,
      ).catchError((error, stackTrace) {
        print(
          '[GlobalErrorReporter] 离线日志补发失败: $error',
        );
      }),
    );
  }

  /// 清除当前错误上报凭证。
  ///
  /// 退出登录、卡密失效时调用。
  /// 清除后新产生的错误日志只会保存到本地。
  void clearAuthCredentials() {
    _cardKey = null;

    print('[GlobalErrorReporter] 已清除错误上报凭证');
  }

  /// 统一错误上报入口。
  ///
  /// 未登录：保存到本地缓存。
  /// 已登录：异步发送到当前卡密对应的 API 服务器。
  Future<void> reportError(AppErrorLog log) async {
    final currentCardKey = _cardKey;

    // 未登录状态下，不向服务器发送错误日志。
    if (currentCardKey == null || currentCardKey.isEmpty) {
      unawaited(
        ErrorLogCacheService.saveToCache(log).catchError(
          (error, stackTrace) {
            print(
              '[GlobalErrorReporter] 错误日志缓存失败: $error',
            );
          },
        ),
      );
      return;
    }

    // 在本次请求开始时固定服务器地址和卡密，
    // 避免请求过程中用户退出或切换账号造成凭证混乱。
    final currentApiUrl = _apiUrl;

    unawaited(
      _sendReportAsync(
        log,
        cardKey: currentCardKey,
        apiUrl: currentApiUrl,
      ),
    );
  }

  /// 内部异步发送逻辑。
  ///
  /// 发送失败或服务器返回非 200 状态码时，
  /// 将错误日志重新保存到本地缓存。
  Future<void> _sendReportAsync(
    AppErrorLog log, {
    required String cardKey,
    required String apiUrl,
  }) async {
    try {
      final response = await http.post(
        Uri.parse(apiUrl),
        headers: {
          'Content-Type': 'application/json',
          'X-Card-Key': cardKey,
        },
        body: jsonEncode({
          'errorType': log.errorType,
          'message': log.message,
          'stackTrace': log.stackTrace,
          'timestamp': log.timestamp,
        }),
      );

      if (response.statusCode != 200) {
        print(
          '[GlobalErrorReporter] 上报失败，'
          'HTTP 状态码: ${response.statusCode}',
        );

        await ErrorLogCacheService.saveToCache(log);
      }
    } catch (e) {
      // 网络异常时，将日志保存到本地，等待后续补发。
      print('[GlobalErrorReporter] 网络上报异常: $e');

      await ErrorLogCacheService.saveToCache(log);
    }
  }
}
