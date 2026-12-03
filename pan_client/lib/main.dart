
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'pages/login_page.dart';
import 'pages/download_page.dart';
import 'pages/settings_page.dart';
import 'pages/file_page.dart';
import 'settings/settings_manager.dart';

import 'services/mihomo_service.dart';
import 'services/traffic_reporter.dart';
import 'services/global_error_handler.dart';
import 'services/global_error_reporter.dart';
import 'services/proxy/baidu_proxy_service.dart';

import 'download/download_manager.dart';

import 'config/api_config.dart';
import 'api/dio_client.dart';

/// 全局 Navigator Key。
///
/// 供非 Widget 代码使用，例如全局错误回调中弹窗和页面跳转。
final GlobalKey<NavigatorState> navigatorKey =
    GlobalKey<NavigatorState>();

/// 根据本地保存的卡密选择 API 后端。
///
/// 卡密规则：
/// - 四段卡密：使用 bd-pan.mtd.dpdns.org
/// - 三段卡密：使用 baidu-pan.mtd.dpdns.org
///
/// 主 Isolate 和后台 Isolate 都必须单独调用本函数，
/// 因为不同 Isolate 的静态变量不共享。
///
/// 返回本地保存的卡密；没有卡密时返回空字符串。
Future<String> initializeBackendFromSavedCard() async {
  final prefs = await SharedPreferences.getInstance();

  final savedCardCode =
      prefs.getString('saved_card_code') ?? '';

  if (savedCardCode.isNotEmpty) {
    final matched =
        ApiConfig.selectBackendByCardCode(savedCardCode);

    if (matched) {
      print(
        '=== [Backend] 已根据卡密选择后端: '
        '${ApiConfig.baseUrl} ===',
      );
    } else {
      // 卡密格式不正确时，恢复默认服务器。
      ApiConfig.resetBackend();

      print(
        '=== [Backend] 卡密格式无效，'
        '使用默认后端: ${ApiConfig.baseUrl} ===',
      );
    }
  } else {
    // 没有保存卡密时，使用默认服务器。
    ApiConfig.resetBackend();

    print(
      '=== [Backend] 本地没有保存卡密，'
      '使用默认后端: ${ApiConfig.baseUrl} ===',
    );
  }

  // 更新 Dio 的 baseUrl，保证后续 API 请求使用正确服务器。
  DioClient().refreshBaseUrl();

  return savedCardCode;
}

/// 初始化当前 Isolate 的错误日志上报凭证。
///
/// GlobalErrorReporter 是 Isolate 内的单例，
/// 因此主 Isolate 和后台 Isolate 需要分别初始化。
Future<void> initializeErrorReporter(String cardCode) async {
  final reporter = GlobalErrorReporter();

  if (cardCode.trim().isEmpty) {
    reporter.clearAuthCredentials();
    return;
  }

  await reporter.setAuthCredentials(cardCode);
}

/// 初始化流量统计服务。
///
/// 使用当前 ApiConfig.baseUrl，确保流量统计跟随当前卡密后端。
void initializeTrafficReporter(String cardCode) {
  if (cardCode.trim().isEmpty) {
    print(
      '=== [Traffic] 没有有效卡密，跳过流量统计初始化 ===',
    );
    return;
  }

  final currentServerUrl = ApiConfig.baseUrl;

  print(
    '=== [Traffic] 初始化流量统计服务: '
    '$currentServerUrl ===',
  );

  final reporter = TrafficReporter(
    serverUrl: currentServerUrl,
    cardCode: cardCode,
  );

  reporter.checkAndReport();

  // 同步下载管理器中的流量上报服务器和卡密。
  DownloadManager.instance.updateTrafficReporter(
    serverUrl: currentServerUrl,
    cardCode: cardCode,
  );
}

/// 恢复默认 API 后端。
///
/// 退出登录或卡密失效时调用。
void resetApiBackend() {
  ApiConfig.resetBackend();

  // 同步更新 Dio 的 baseUrl。
  DioClient().refreshBaseUrl();

  print(
    '=== [Backend] 已恢复默认后端: '
    '${ApiConfig.baseUrl} ===',
  );
}

/// 全局处理卡密异常、清理本地凭证并强制返回登录页面。
Future<void> handleAuthErrorAndLogout(
  String errorMessage,
) async {
  print(
    '=== [Auth] 触发全局强退逻辑，原因: '
    '$errorMessage ===',
  );

  // 1. 删除本地保存的卡密。
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove('saved_card_code');

  // 2. 清除当前 Isolate 的错误上报凭证。
  GlobalErrorReporter().clearAuthCredentials();

  // 3. 暂停所有正在进行的下载任务。
  await DownloadManager.instance.pauseAll();

  // 4. 恢复默认 API 后端。
  resetApiBackend();

  // 5. 获取全局 Context，显示强制重新登录弹窗。
  final context = navigatorKey.currentContext;

  if (context == null || !context.mounted) {
    print(
      '=== [Auth] 当前没有可用页面 Context，'
      '已完成本地凭证清理 ===',
    );
    return;
  }

  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
      },
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: Colors.red,
            ),
            SizedBox(width: 8),
            Text('账号凭证异常'),
          ],
        ),
        content: Text(
          errorMessage.isNotEmpty
              ? errorMessage
              : '您的卡密已被禁用或过期，请重新登录。',
          style: const TextStyle(fontSize: 15),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              // 关闭弹窗并清空原有页面栈。
              Navigator.of(dialogContext).pop();

              navigatorKey.currentState?.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => const LoginPage(),
                ),
                (route) => false,
              );
            },
            child: const Text('确定并重新登录'),
          ),
        ],
      ),
    ),
  );
}

/// 全局 HTTP 代理配置。
///
/// 两个 mtd.dpdns.org API 后端都通过本地 HTTP 代理访问。
/// 其他域名继续使用原来的 SOCKS5 代理。
class AppHttpOverrides extends HttpOverrides {
  final String host;
  final int port;

  static const String proxyHost = '127.0.0.1';
  static const int proxyPort = 56558;

  AppHttpOverrides({
    this.host = '127.0.0.1',
    required this.port,
  });

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);

    client.findProxy = (uri) {
      if (uri.host.contains('mtd.dpdns.org')) {
        return 'PROXY $proxyHost:$proxyPort; DIRECT';
      }

      return 'SOCKS5 $host:$port; SOCKS $host:$port';
    };

    client.connectionTimeout = const Duration(seconds: 4);

    // 保留原有证书回调设置。
    client.badCertificateCallback = (cert, host, port) => true;

    return client;
  }
}

/// Flutter 应用入口。
void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // 软件启动时清空本地目录缓存。
  await clearAllDirCache();

  // 启动百度代理服务。
  await BaiduProxyService().start();

  // 注册全局卡密异常回调。
  onAuthError = handleAuthErrorAndLogout;

  // 判断是否由后台服务 Isolate 启动。
  if (Platform.isAndroid || Platform.isIOS) {
    if (args.contains('_flutter_background_service_')) {
      // 后台 Isolate 必须独立读取卡密并选择 API 后端。
      final currentCardCode =
          await initializeBackendFromSavedCard();

      // 初始化后台 Isolate 的错误上报凭证。
      await initializeErrorReporter(currentCardCode);

      // 初始化设置管理器。
      await SettingsManager.instance.init();

      // 后端选择完成后再恢复下载任务。
      await DownloadManager.instance.loadTasksFromLocal();

      // 初始化后台流量统计。
      initializeTrafficReporter(currentCardCode);

      return;
    }
  }

  // 主 App 初始化与启动交给全局错误处理器。
  GlobalErrorHandler.init(
    builder: () async {
      // 桌面平台窗口初始化。
      if (Platform.isWindows ||
          Platform.isLinux ||
          Platform.isMacOS) {
        await windowManager.ensureInitialized();

        windowManager.waitUntilReadyToShow(null, () async {
          await windowManager.setPreventClose(true);
        });
      }

      // Android 平台初始化后台下载服务。
      if (Platform.isAndroid) {
        await initializeBackgroundService();
      }

      // 设置全局 HTTP 代理。
      HttpOverrides.global = AppHttpOverrides(
        host: '127.0.0.1',
        port: 56558,
      );

      // 初始化设置管理器。
      await SettingsManager.instance.init();

      // 启动 Mihomo 服务。
      await MihomoService.start();

      // 先根据保存的卡密选择 API 后端。
      final currentCardCode =
          await initializeBackendFromSavedCard();

      // 初始化当前 Isolate 的错误上报凭证。
      await initializeErrorReporter(currentCardCode);

      // 后端选择完成后再加载本地下载任务。
      await DownloadManager.instance.loadTasksFromLocal();

      // 初始化流量统计。
      initializeTrafficReporter(currentCardCode);

      return const MyApp();
    },
  );
}

/// 初始化 Android 后台下载服务。
Future<void> initializeBackgroundService() async {
  if (!Platform.isAndroid) return;

  final service = FlutterBackgroundService();

  const AndroidNotificationChannel channel =
      AndroidNotificationChannel(
    'download_service_channel',
    '后台下载服务',
    description: '用于保持网盘客户端后台下载任务正常运行',
    importance: Importance.low,
  );

  final FlutterLocalNotificationsPlugin
      flutterLocalNotificationsPlugin =
      FlutterLocalNotificationsPlugin();

  await flutterLocalNotificationsPlugin
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(channel);

  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onStartBackgroundService,
      autoStart: true,
      isForegroundMode: true,
      notificationChannelId: 'download_service_channel',
      initialNotificationTitle: '网盘客户端',
      initialNotificationContent: '后台下载服务运行中...',
      foregroundServiceNotificationId: 888,
    ),
    iosConfiguration: IosConfiguration(
      autoStart: true,
      onForeground: onStartBackgroundService,
    ),
  );

  await service.startService();
}

/// Android 后台服务入口。
///
/// 后台服务运行在独立 Isolate 中。
/// 因此不能直接使用主 Isolate 中已经选择的 ApiConfig，
/// 必须重新读取卡密并选择服务器。
@pragma('vm:entry-point')
void onStartBackgroundService(
  ServiceInstance service,
) async {
  WidgetsFlutterBinding.ensureInitialized();

  // 捕获后台 Isolate 未处理的异常。
  PlatformDispatcher.instance.onError = (error, stack) {
    print('=== [后台 Isolate 错误] $error ===');
    return true;
  };

  // 1. 后台 Isolate 独立选择 API 后端。
  final currentCardCode =
      await initializeBackendFromSavedCard();

  // 2. 初始化后台 Isolate 的错误上报凭证。
  await initializeErrorReporter(currentCardCode);

  // 3. 初始化设置管理器。
  await SettingsManager.instance.init();

  // 4. 后端选择完成后恢复下载任务。
  await DownloadManager.instance.loadTasksFromLocal();

  // 5. 初始化后台流量统计。
  initializeTrafficReporter(currentCardCode);

  // 接收 UI 发来的开始下载指令。
  service.on('start_download').listen((event) {
    if (event != null) {
      final String? taskId = event['taskId'];

      print(
        '=== [后台服务] 收到 UI 指令，'
        '开始下载任务: $taskId ===',
      );
    }
  });

  // 接收停止后台服务指令。
  service.on('stop_service').listen((event) {
    service.stopSelf();
  });
}

/// 应用根 Widget。
class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// 应用根 Widget 状态。
class _MyAppState extends State<MyApp>
    with WidgetsBindingObserver, WindowListener {
  @override
  void initState() {
    super.initState();

    // 监听应用生命周期。
    WidgetsBinding.instance.addObserver(this);

    // 桌面平台监听窗口事件。
    if (Platform.isWindows ||
        Platform.isLinux ||
        Platform.isMacOS) {
      windowManager.addListener(this);
    }
  }

  @override
  void dispose() {
    // 移除应用生命周期监听。
    WidgetsBinding.instance.removeObserver(this);

    // 移除桌面窗口监听。
    if (Platform.isWindows ||
        Platform.isLinux ||
        Platform.isMacOS) {
      windowManager.removeListener(this);
    }

    super.dispose();
  }

  /// 桌面窗口关闭事件。
  @override
  void onWindowClose() {
    MihomoService.stop();
    exit(0);
  }

  /// 应用生命周期变化。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      MihomoService.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Pan Client',
      routes: {
        '/download': (context) => const DownloadPage(),
        '/settings': (context) => const SettingsPage(),
      },
      home: const LoginPage(),
    );
  }
}
