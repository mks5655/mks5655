
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../models/app_error_log.dart';
import '../services/global_error_reporter.dart';
import '../config/api_config.dart';

/// 全局 Dio 客户端网络管理类。
///
/// 包含两个独立的 Dio 实例：
///
/// 1. apiDio：
///    后端 API 请求，代理优先，代理不可用时允许 DIRECT 直连。
///
/// 2. downloadDio：
///    百度网盘文件直链下载，严格绑定本地代理。
///    不允许 DIRECT 直连，代理探针失败时拒绝请求。
///
/// 代理链路：
/// Flutter DownloadEngine
///     ↓
/// downloadDio
///     ↓
/// 本地代理 127.0.0.1:56558
///     ↓
/// BaiduProxyEngine
///     ↓
/// 百度代理节点
///     ↓
/// 百度网盘 CDN
class DioClient {
  // ===========================================================================
  // 单例
  // ===========================================================================

  /// 全局唯一实例。
  static final DioClient _instance = DioClient._internal();

  /// 保留原来的 DioClient() 调用方式。
  factory DioClient() => _instance;

  /// 私有构造函数，避免外部创建多个实例。
  DioClient._internal() {
    _initializeApiDio();
    _initializeDownloadDio();
  }

  // ===========================================================================
  // 代理配置
  // ===========================================================================

  /// 本地代理监听地址。
  static const String proxyHost = '127.0.0.1';

  /// 本地代理监听端口。
  ///
  /// 注意：
  /// 必须与 BaiduProxyService 实际监听端口保持一致。
  static const int proxyPort = 56558;

  /// API 专用 Dio。
  late final Dio apiDio;

  /// 文件下载专用 Dio。
  late final Dio downloadDio;

  /// 兼容旧代码中 client.dio 的调用方式。
  Dio get dio => apiDio;

  /// 代理日志开关。
  ///
  /// 调试完成后可以设置为 false。
  static const bool enableProxyLog = true;

  // ===========================================================================
  // 根证书
  // ===========================================================================

  /// Let's Encrypt 官方根证书 ISRG Root X1。
  static const String _isrgRootX1Pem = r'''
-----BEGIN CERTIFICATE-----
MIIFazCCA1OgAwIBAgIRAIIQz7DSQONZRGPgu2OCiwAwDQYJKoZIhvcNAQELBQAw
TzELMAkGA1UEBhMCVVMxKTAnBgNVBAoTIEludGVybmV0IFNlY3VyaXR5IFJlc2Vh
cmNoIEdyb3VwMRUwEwYDVQQDEwxJU1JHIFJvb3QgWDEwHhcNMTUwNjA0MTEwNDM4
WhcNMzUwNjA0MTEwNDM4WjBPMQswCQYDVQQGEwJVUzEpMCcGA1UEChMgSW50ZXJu
ZXQgU2VjdXJpdHkgUmVzZWFyY2ggR3JvdXAxFTATBgNVBAMTDElTUkcgUm9vdCBY
MTCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoCggIBAK3oJHP0FDfzm54rVygc
h77ct984kIxuPOZXoHj3dcKi/vVqbvYATyjb3miGbESTtrFj/RQSa78f0uoxmyF+
0TM8ukj13Xnfs7j/EvEhmkvBioZxaUpmZmyPfjxwv60pIgbz5MDmgK7iS4+3mX6U
A5/TR5d8mUgjU+g4rk8Kb4Mu0UlXjIB0ttov0DiNewNwIRt18jA8+o+u3dpjq+sW
T8KOEUt+zwvo/7V3LvSye0rgTBIlDHCNAymg4VMk7BPZ7hm/ELNKjD+Jo2FR3qyH
B5T0Y3HsLuJvW5iB4YlcNHlsdu87kGJ55tukmi8mxdAQ4Q7e2RCOFvu396j3x+UC
B5iPNgiV5+I3lg02dZ77DnKxHZu8A/lJBdiB3QW0KtZB6awBdpUKD9jf1b0SHzUv
KBds0pjBqAlkd25HN7rOrFleaJ1/ctaJxQZBKT5ZPt0m9STJEadao0xAH0ahmbWn
OlFuhjuefXKnEgV4We0+UXgVCwOPjdAvBbI+e0ocS3MFEvzG6uBQE3xDk3SzynTn
jh8BCNAw1FtxNrQHusEwMFxIt4I7mKZ9YIqioymCzLq9gwQbooMDQaHWBfEbwrbw
qHyGO0aoSCqI3Haadr8faqU9GY/rOPNk3sgrDQoo//fb4hVC1CLQJ13hef4Y53CI
rU7m2Ys6xt0nUW7/vGT1M0NPAgMBAAGjQjBAMA4GA1UdDwEB/wQEAwIBBjAPBgNV
HRMBAf8EBTADAQH/MB0GA1UdDgQWBBR5tFnme7bl5AFzgAiIyBpY9umbbjANBgkq
hkiG9w0BAQsFAAOCAgEAVR9YqbyyqFDQDLHYGmkgJykIrGF1XIpu+ILlaS/V9lZL
ubhzEFnTIZd+50xx+7LSYK05qAvqFyFWhfFQDlnrzuBZ6brJFe+GnY+EgPbk6ZGQ
3BebYhtF8GaV0nxvwuo77x/Py9auJ/GpsMiu/X1+mvoiBOv/2X/qkSsisRmOj/KK
NFtY2PwByVS5uCbMiogziUwthDyC3+6WVwW6LLv3xLfHTjuCvjHIInNzktHCgKQ5
ORAzI4JMPJ+GslWYHb4phowim57iaztXOoJwTdwJx4nLCgdNbOhdjsnvzqvHu7Ur
TkXWStAmzOVyyghqpZXjFaH3pO3JLF+l+/+sKAIuvtd7u+Nxe5AW0wdeRlN8NwdC
jNPElpzVmbUq4JUagEiuTDkHzsxHpFKVK7q4+63SM1N95R1NbdWhscdCb+ZAJzVc
oyi3B43njTOQ5yOf+1CceWxG1bQVs5ZufpsMljq4Ui0/1lvh+wjChP4kqKOJ2qxq
4RgqsahDYVvTH9w7jXbyLeiNdd8XM2w9U/t7y0Ff/9yi0GE44Za4rF2LN9d11TPA
mRGunUHBcnWEvgJBQl9nJEiU0Zsnvgc/ubhPgXRR4Xq37Z0j4r7g1SgEEzwxA57d
emyPxgcYxn/eR44/KJ4EBs+lVDR3veyJm+kXQ99b21/+jh5Xos1AnX5iItreGCc=
-----END CERTIFICATE-----
''';

  /// Google Trust Services 官方根证书 GTS Root R1。
  static const String _gtsRootR1Pem = r'''
-----BEGIN CERTIFICATE-----
MIIFVzCCAz+gAwIBAgINAgPlk28xsBNJiGuiFzANBgkqhkiG9w0BAQwFADBHMQsw
CQYDVQQGEwJVUzEiMCAGA1UEChMZR29vZ2xlIFRydXN0IFNlcnZpY2VzIExMQzEU
MBIGA1UEAxMLR1RTIFJvb3QgUjEwHhcNMTYwNjIyMDAwMDAwWhcNMzYwNjIyMDAw
MDAwWjBHMQswCQYDVQQGEwJVUzEiMCAGA1UEChMZR29vZ2xlIFRydXN0IFNlcnZp
Y2VzIExMQzEUMBIGA1UEAxMLR1RTIFJvb3QgUjEwggIiMA0GCSqGSIb3DQEBAQUA
A4ICDwAwggIKAoICAQC2EQKLHuOhd5s73L+UPreVp0A8of2C+X0yBoJx9vaMf/vo
27xqLpeXo4xL+Sv2sfnOhB2x+cWX3u+58qPpvBKJXqeqUqv4IyfLpLGcY9vXmX7w
Cl7raKb0xlpHDU0QM+NOsROjyBhsS+z8CZDfnWQpJSMHobTSPS5g4M/SCYe7zUjw
TcLCeoiKu7rPWRnWr4+wB7CeMfGCwcDfLqZtbBkOtdh+JhpFAz2weaSUKK0Pfybl
qAj+lug8aJRT7oM6iCsVlgmy4HqMLnXWnOunVmSPlk9orj2XwoSPwLxAwAtcvfaH
szVsrBhQf4TgTM2S0yDpM7xSma8ytSmzJSq0SPly4cpk9+aCEI3oncKKiPo4Zor8
Y/kB+Xj9e1x3+naH+uzfsQ55lVe0vSbv1gHR6xYKu44LtcXFilWr06zqkUspzBmk
MiVOKvFlRNACzqrOSbTqn3yDsEB750Orp2yjj32JgfpMpf/VjsPOS+C12LOORc92
wO1AK/1TD7Cn1TsNsYqiA94xrcx36m97PtbfkSIS5r762DL8EGMUUXLeXdYWk70p
aDPvOmbsB4om3xPXV2V4J95eSRQAogB/mqghtqmxlbCluQ0WEdrHbEg8QOB+DVrN
VjzRlwW5y0vtOUucxD/SVRNuJLDWcfr0wbrM7Rv1/oFB2ACYPTrIrnqYNxgFlQID
AQABo0IwQDAOBgNVHQ8BAf8EBAMCAYYwDwYDVR0TAQH/BAUwAwEB/zAdBgNVHQ4E
FgQU5K8rJnEaK0gnhS9SZizv8IkTcT4wDQYJKoZIhvcNAQEMBQADggIBAJ+qQibb
C5u+/x6Wki4+omVKapi6Ist9wTrYggoGxval3sBOh2Z5ofmmWJyq+bXmYOfg6LEe
QkEzCzc9zolwFcq1JKjPa7XSQCGYzyI0zzvFIoTgxQ6KfF2I5DUkzps+GlQebtuy
h6f88/qBVRRiClmpIgUxPoLW7ttXNLwzldMXG+gnoot7TiYaelpkttGsN/H9oPM4
7HLwEXWdyzRSjeZ2axfG34arJ45JK3VmgRAhpuo+9K4l/3wV3s6MJT/KYnAK9y8J
ZgfIPxz88NtFMN9iiMG1D53Dn0reWVlHxYciNuaCp+0KueIHoI17eko8cdLiA6Ef
MgfdG+RCzgwARWGAtQsgWSl4vflVy2PFPEz0tv/bal8xa5meLMFrUKTX5hgUvYU/
Z6tGn6D/Qqc6f1zLXbBwHSs09dR2CQzreExZBfMzQsNhFRAbd03OIozUhfJFfbdT
6u9AWpQKXCBfTkBdYiJ23//OYb2MI3jSNwLgjt7RETeJ9r/tSQdirpLsQBqvFAnZ
0E6yove+7u7Y/9waLd64NnHi/Hm3lCXRSHNboTXns5lndcEZOitHTtNCjv0xyBZm
2tIMPNuzjsmhDYAPexZ3FL//2wmUspO8IFgV6dtxQ/PeEMMA3KgqlbbC1j+Qa3bb
bP6MvPJwNQzcmRk13NfIRmPVNnGuV/u3gm3c
-----END CERTIFICATE-----
''';

  // ===========================================================================
  // 日志
  // ===========================================================================

  /// 统一代理调试日志。
  ///
  /// 所有日志使用 [PROXY DEBUG] 前缀，方便筛选。
  static void _proxyLog(String message) {
    if (!enableProxyLog) return;

    print(
      '\n'
      '╔══════════════════════════════════════════════════\n'
      '║ [PROXY DEBUG] $message\n'
      '║ 时间: ${DateTime.now().toIso8601String()}\n'
      '╚══════════════════════════════════════════════════\n',
    );
  }

  /// 统一上报异常。
  static void _reportException(
    String errorType,
    String message, [
    dynamic stackTrace,
  ]) {
    GlobalErrorReporter().reportError(
      AppErrorLog(
        errorType: errorType,
        message: message,
        stackTrace:
            stackTrace?.toString() ?? StackTrace.current.toString(),
        timestamp: DateTime.now().millisecondsSinceEpoch.toString(),
      ),
    );
  }

  // ===========================================================================
  // API Dio 初始化
  // ===========================================================================

  /// 初始化后端 API 专用 Dio。
  ///
  /// 代理优先，代理不可用时允许 DIRECT。
  /// TLS 只信任预置的根证书。
  void _initializeApiDio() {
    _proxyLog('初始化 API Dio');

    apiDio = Dio(
      BaseOptions(
        baseUrl: ApiConfig.baseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 60),
        headers: {
          'Accept': 'application/json',
        },
      ),
    );

    apiDio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        _proxyLog('创建 API HttpClient');

        final securityContext =
            SecurityContext(withTrustedRoots: false);

        try {
          final combinedPem =
              '${_isrgRootX1Pem.trim()}\n\n${_gtsRootR1Pem.trim()}\n';

          final List<int> certBytes = utf8.encode(combinedPem);

          securityContext.setTrustedCertificatesBytes(certBytes);

          _proxyLog('API TLS 根证书载入成功：ISRG Root X1 + GTS Root R1');
        } catch (e, stackTrace) {
          _proxyLog('API TLS 根证书载入失败：$e');

          _reportException(
            'DioClientTLSError',
            '加载官方 Trust Anchors 根证书失败: $e',
            stackTrace,
          );
        }

        final client = HttpClient(context: securityContext);

        // API 使用代理优先，代理失败时允许直连。
        client.findProxy = (uri) {
          _proxyLog('''
========== API 代理选择 ==========
请求地址: $uri
代理地址: $proxyHost:$proxyPort
代理模式: PROXY 优先
直连回退: 允许
==================================
''');

          return 'PROXY $proxyHost:$proxyPort; DIRECT';
        };

        // 不允许未知证书通过。
        client.badCertificateCallback =
            (X509Certificate cert, String host, int port) {
          final msg =
              '检测到证书异常！Host: $host, Port: $port, Issuer: ${cert.issuer}';

          _proxyLog(msg);

          _reportException(
            'NetworkCapturedWarning',
            '检测到中间人抓包/伪造 CA 证书: $msg '
            '(Subject: ${cert.subject})',
            StackTrace.current,
          );

          return false;
        };

        return client;
      },
    );

    _proxyLog('API Dio 初始化完成');
  }

  // ===========================================================================
  // 下载 Dio 初始化
  // ===========================================================================

  /// 初始化百度网盘文件下载 Dio。
  ///
  /// 核心安全要求：
  /// 1. 只能连接本地代理。
  /// 2. 不允许 DIRECT。
  /// 3. 下载请求发出前执行代理探针。
  /// 4. 探针失败直接拒绝请求。
  void _initializeDownloadDio() {
    _proxyLog('初始化百度网盘 downloadDio');

    downloadDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 60),

        // 禁用自动重定向。
        // 避免重定向后的目标请求无法被明确检查。
        followRedirects: false,
      ),
    );

    downloadDio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        _proxyLog('创建下载专用 HttpClient');

        final client = HttpClient();

        // -------------------------------------------------------
        // 强制使用本地代理。
        //
        // 注意：这里没有 DIRECT。
        // Dart 不会在代理连接失败时自动选择直连。
        // -------------------------------------------------------
        client.findProxy = (uri) {
          final proxy = 'PROXY $proxyHost:$proxyPort';

          _proxyLog('''
========== 下载代理选择 ==========
目标地址: $uri
代理地址: $proxyHost:$proxyPort
代理规则: $proxy
允许直连: 否
==================================
''');

          return proxy;
        };

        // 本地代理连接超时。
        client.connectionTimeout = const Duration(seconds: 4);

        // 保留你原来的百度直链证书处理方式。
        // 注意：这会接受无效证书，存在中间人攻击风险。
        client.badCertificateCallback =
            (X509Certificate cert, String host, int port) {
          _proxyLog('''
========== 下载 TLS 证书 ==========
Host: $host
Port: $port
Issuer: ${cert.issuer}
当前策略: 允许证书通过
==================================
''');

          return true;
        };

        return client;
      },
    );

    // -----------------------------------------------------------
    // 下载代理安全熔断拦截器。
    // -----------------------------------------------------------
    downloadDio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          _proxyLog('''
========== 下载请求开始 ==========
请求地址: ${options.uri}
请求方法: ${options.method}
请求头: ${options.headers}
本地代理: $proxyHost:$proxyPort
代理模式: 强制 PROXY
直连兜底: 禁止
==================================
''');

          // 下载前执行本地端口 + 公网探针。
          final bool isNodeAlive =
              await _checkProxyAndNodeAlive(proxyHost, proxyPort);

          if (!isNodeAlive) {
            final errorMsg =
                '代理探针失败，已阻止下载请求，禁止直连。URL: ${options.uri}';

            _proxyLog('''
<!!!> 下载安全熔断
请求地址: ${options.uri}
本地代理: $proxyHost:$proxyPort
探针结果: 失败
处理方式: 拒绝请求
直连兜底: 禁止
==================================
''');

            _reportException(
              'ProxyFuseTriggeredError',
              errorMsg,
              StackTrace.current,
            );

            // 直接拒绝请求。
            // 不会将请求发送到公网目标地址。
            return handler.reject(
              DioException(
                requestOptions: options,
                error: errorMsg,
                type: DioExceptionType.connectionError,
              ),
            );
          }

          _proxyLog('''
========== 代理探针通过 ==========
本地代理: $proxyHost:$proxyPort
公网探测: 成功
请求地址: ${options.uri}
处理方式: 允许通过代理发送
==================================
''');

          return handler.next(options);
        },

        // -------------------------------------------------------
        // 下载响应日志。
        // -------------------------------------------------------
        onResponse: (response, handler) {
          _proxyLog('''
========== 下载收到响应 ==========
请求地址: ${response.requestOptions.uri}
HTTP 状态码: ${response.statusCode}
响应头: ${response.headers}
==================================
''');

          // 禁止自动重定向时，遇到 3xx 会在这里显示。
          if (response.statusCode != null &&
              response.statusCode! >= 300 &&
              response.statusCode! < 400) {
            _proxyLog('''
<!!!> 检测到 HTTP 重定向
原始地址: ${response.requestOptions.uri}
状态码: ${response.statusCode}
Location: ${response.headers.value('location')}
注意: 当前不会自动跟随重定向
==================================
''');
          }

          return handler.next(response);
        },

        // -------------------------------------------------------
        // 下载异常日志。
        // -------------------------------------------------------
        onError: (DioException err, handler) {
          _proxyLog('''
========== 下载 Dio 异常 ==========
请求地址: ${err.requestOptions.uri}
异常类型: ${err.type}
异常信息: ${err.message}
底层异常: ${err.error}
HTTP 状态: ${err.response?.statusCode}
==================================
''');

          _reportException(
            'DownloadDioError',
            '直链下载网络异常: ${err.message} '
            '(Type: ${err.type})',
            err.stackTrace,
          );

          return handler.next(err);
        },
      ),
    );

    _proxyLog('downloadDio 初始化完成：强制代理模式');
  }

  // ===========================================================================
  // 代理连通性探针
  // ===========================================================================

  /// 检测本地代理端口和代理公网连通性。
  ///
  /// 第一步：
  /// Socket.connect 检查本地代理是否监听。
  ///
  /// 第二步：
  /// 使用独立 HttpClient，通过本地代理访问 Cloudflare。
  ///
  /// 注意：
  /// 这个探针验证的是 Cloudflare 公网访问能力。
  /// 它不保证百度网盘 CDN 的特定目标连接一定可用。
  Future<bool> _checkProxyAndNodeAlive(
    String host,
    int port,
  ) async {
    HttpClient? client;
    Socket? socket;

    try {
      // ---------------------------------------------------------
      // 第一步：检测本地代理端口。
      // ---------------------------------------------------------
      _proxyLog('检查本地代理端口：$host:$port');

      socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(milliseconds: 300),
      );

      _proxyLog('''
<OK> 本地代理端口连接成功
地址: $host:$port
说明: 本地代理服务正在监听
==================================
''');

      socket.destroy();
      socket = null;

      // ---------------------------------------------------------
      // 第二步：通过本地代理访问公网。
      // ---------------------------------------------------------
      _proxyLog('开始进行公网代理探针测试');

      client = HttpClient();

      client.connectionTimeout = const Duration(milliseconds: 1200);

      client.findProxy = (uri) {
        final proxy = 'PROXY $host:$port';

        _proxyLog('''
========== 探针代理选择 ==========
探测目标: $uri
代理规则: $proxy
允许直连: 否
==================================
''');

        return proxy;
      };

      // Cloudflare 204 探针。
      final request = await client.getUrl(
        Uri.parse('http://cp.cloudflare.com/generate_204'),
      );

      final response = await request.close();

      _proxyLog('''
========== 公网探针响应 ==========
目标: cp.cloudflare.com
HTTP 状态码: ${response.statusCode}
==================================
''');

      // 消费响应内容，释放响应流。
      await response.drain<void>();

      final bool success =
          response.statusCode == 204 ||
          response.statusCode == 200;

      if (success) {
        _proxyLog('公网代理探针成功，允许下载请求继续');
      } else {
        _proxyLog(
          '公网代理探针失败，HTTP 状态码: ${response.statusCode}',
        );
      }

      return success;
    } catch (e, stackTrace) {
      _proxyLog('''
<!!!> 代理探针异常
代理地址: $host:$port
异常: $e
结果: 判定代理不可用
处理: 阻止下载请求
==================================
''');

      _reportException(
        'ProxyProbeCheckFailed',
        '代理探针连通性检测失败 ($host:$port): $e',
        stackTrace,
      );

      return false;
    } finally {
      // 确保 Socket 释放。
      socket?.destroy();

      // 确保探针 HttpClient 释放。
      client?.close(force: true);
    }
  }

  // ===========================================================================
  // API 后端切换
  // ===========================================================================

  /// 切换 API 后端后，更新现有 API Dio 的 baseUrl。
  ///
  /// downloadDio 不依赖 API 域名，因此不需要修改。
  void refreshBaseUrl() {
    apiDio.options.baseUrl = ApiConfig.baseUrl;

    _proxyLog('''
========== API 后端切换 ==========
当前 API BaseUrl: ${ApiConfig.baseUrl}
downloadDio: 不受影响
==================================
''');
  }
}
