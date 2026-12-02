
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/user_api.dart';
import '../api/dio_client.dart';
import '../config/api_config.dart';
import '../download/download_manager.dart';
import '../services/global_error_reporter.dart';
import 'home_page.dart';

/// 登录页面
///
/// 主要功能：
/// 1. 根据卡密格式自动选择对应的后端服务器。
/// 2. 支持手动输入卡密登录。
/// 3. 支持读取本地保存的卡密自动登录。
/// 4. 登录成功后保存卡密及同步更新流量上报配置。
/// 5. 登录失败时恢复默认后端，避免后续请求使用错误域名。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  /// 卡密输入框控制器
  final TextEditingController controller = TextEditingController();

  /// 用户 API 实例
  final UserApi api = UserApi();

  /// 登录加载状态
  bool loading = false;

  /// 登录错误提示
  String error = "";

  @override
  void initState() {
    super.initState();

    // 页面加载后检查本地保存的卡密，尝试自动登录。
    _checkAutoLogin();
  }

  /// 读取本地保存的卡密并自动登录
  ///
  /// 自动登录也会经过 login() 方法，因此同样会根据卡密格式
  /// 选择正确的后端，不会直接使用默认域名请求。
  Future<void> _checkAutoLogin() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // 读取之前保存的卡密。
      final savedCode = prefs.getString('saved_card_code');

      if (!mounted) return;

      if (savedCode != null && savedCode.trim().isNotEmpty) {
        // 自动填充卡密。
        controller.text = savedCode.trim();

        // 自动发起登录。
        await login();
      }
    } catch (e) {
      debugPrint('自动登录初始化失败：$e');
    }
  }

  /// 登录方法
  ///
  /// 根据卡密格式选择服务器，然后请求对应服务器验证卡密。
  Future<void> login() async {
    // 防止用户连续点击或自动登录与手动登录重复执行。
    if (loading) return;

    // 读取并规范化卡密。
    final code = controller.text.trim().toUpperCase();

    // 检查是否输入卡密。
    if (code.isEmpty) {
      setState(() {
        error = "请输入卡密";
      });
      return;
    }

    // 更新输入框中的格式，统一使用大写。
    controller.value = TextEditingValue(
      text: code,
      selection: TextSelection.collapsed(offset: code.length),
    );

    // ==========================================================
    // 第一步：根据卡密格式选择后端
    // ==========================================================

    final bool matched =
        ApiConfig.selectBackendByCardCode(code);

    if (!matched) {
      // 格式错误时恢复默认后端，避免保留上一次选择的域名。
      ApiConfig.resetBackend();
      DioClient().refreshBaseUrl();

      setState(() {
        error = "卡密格式不正确，请检查卡密";
      });
      return;
    }

    // ==========================================================
    // 第二步：更新全局 Dio 的 API 请求地址
    // ==========================================================

    // 四段卡密：
    // https://bd-pan.mtd.dpdns.org
    //
    // 三段卡密：
    // https://baidu-pan.mtd.dpdns.org
    //
    // 必须在调用 getFiles() 之前执行。
    DioClient().refreshBaseUrl();

    debugPrint('======================================');
    debugPrint('卡密登录：$code');
    debugPrint('当前 API 后端：${ApiConfig.baseUrl}');
    debugPrint('======================================');

    setState(() {
      loading = true;
      error = "";
    });

    try {
      // ========================================================
      // 第三步：向识别出的后端发送卡密验证请求
      // ========================================================

      final response = await api.getFiles(code);

      // ========================================================
      // 第四步：登录成功，保存卡密
      // ========================================================

      final prefs = await SharedPreferences.getInstance();

      await prefs.setString('saved_card_code', code);

      // ========================================================
      // 第五步：更新全局错误日志上报认证信息
      // ========================================================

      // 后台异步执行，不阻塞登录过程。
      unawaited(
        GlobalErrorReporter().setAuthCredentials(code),
      );

      // ========================================================
      // 第六步：更新下载引擎的流量上报配置
      // ========================================================

      // 使用当前卡密对应的后端地址。
      // 无需重启下载引擎。
      DownloadManager.instance.updateTrafficReporter(
        serverUrl: ApiConfig.baseUrl,
        cardCode: code,
      );

      // ========================================================
      // 第七步：登录成功，进入主页
      // ========================================================

      if (!mounted) return;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => HomePage(
            cardId: response.card.id,
            cardCode: code,
            response: response,
          ),
        ),
      );
    } catch (e, stackTrace) {
      // ========================================================
      // 登录失败：恢复默认后端
      // ========================================================

      debugPrint('卡密登录失败：$e');
      debugPrint('登录异常堆栈：$stackTrace');

      ApiConfig.resetBackend();

      // 同步更新全局 Dio，防止后续请求仍使用失败的后端。
      DioClient().refreshBaseUrl();

      if (!mounted) return;

      setState(() {
        error = e
            .toString()
            .replaceFirst("Exception:", "")
            .trim();
      });
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    // 释放输入框控制器。
    controller.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 350,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(25),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    "请输入卡密",
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 30),

                  // 卡密输入框
                  TextField(
                    controller: controller,
                    enabled: !loading,
                    textCapitalization:
                        TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: "卡密",
                      hintText: "请输入卡密",
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) {
                      if (!loading) {
                        login();
                      }
                    },
                  ),

                  const SizedBox(height: 20),

                  // 错误提示
                  if (error.isNotEmpty) ...[
                    Text(
                      error,
                      style: const TextStyle(
                        color: Colors.red,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 15),
                  ],

                  // 登录按钮
                  SizedBox(
                    width: double.infinity,
                    height: 42,
                    child: ElevatedButton(
                      onPressed: loading ? null : login,
                      child: loading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            )
                          : const Text("进入"),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
