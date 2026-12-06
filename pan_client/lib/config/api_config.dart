/// API 后端统一配置
///
/// 根据卡密格式自动选择对应的后端。
/// 登录成功后，整个应用使用当前选中的后端。
class ApiConfig {
  ApiConfig._();

  /// 四段标准卡密对应的后端
  /// 格式：XXXX-XXXX-XXXX-XXXX
  static const String _longCardBaseUrl =
      'https://bd-pan.mtd.dpdns.org';

  /// 三段卡密对应的后端
  /// 格式：XXXX-XXXX-XXXX
  static const String _shortCardBaseUrl =
      'https://baidu-pan.mtd.dpdns.org';

  /// 四段短尾卡密对应的后端
  /// 格式：XXXX-XXXX-XXXX-XX
  static const String _tenCardBaseUrl =
      'https://ten.mtd.dpdns.org';

  /// 默认后端：退出登录后恢复到这里
  static const String defaultBaseUrl = _shortCardBaseUrl;

  /// 当前正在使用的后端地址
  static String _currentBaseUrl = defaultBaseUrl;

  /// 获取当前 API 基础地址
  static String get baseUrl => _currentBaseUrl;

  /// 根据卡密格式选择后端
  ///
  /// 支持三种卡密格式：
  ///
  /// 1. XXXX-XXXX-XXXX
  ///    后端：https://baidu-pan.mtd.dpdns.org
  ///
  /// 2. XXXX-XXXX-XXXX-XXXX
  ///    后端：https://bd-pan.mtd.dpdns.org
  ///
  /// 3. XXXX-XXXX-XXXX-XX
  ///    后端：https://ten.mtd.dpdns.org
  ///
  /// 返回 true 表示识别成功并完成切换；
  /// 返回 false 表示卡密格式不正确。
  static bool selectBackendByCardCode(String cardCode) {
    final code = cardCode.trim().toUpperCase();

    // 四段标准卡密：XXXX-XXXX-XXXX-XXXX
    final longCardPattern =
        RegExp(r'^[A-Z0-9]{4}(-[A-Z0-9]{4}){3}$');

    // 三段卡密：XXXX-XXXX-XXXX
    final shortCardPattern =
        RegExp(r'^[A-Z0-9]{4}(-[A-Z0-9]{4}){2}$');

    // 四段短尾卡密：XXXX-XXXX-XXXX-XX
    final tenCardPattern =
        RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{2}$');

    // 优先匹配 ten 服务器卡密
    if (tenCardPattern.hasMatch(code)) {
      _currentBaseUrl = _tenCardBaseUrl;
      return true;
    }

    // 匹配 bd-pan 服务器卡密
    if (longCardPattern.hasMatch(code)) {
      _currentBaseUrl = _longCardBaseUrl;
      return true;
    }

    // 匹配 baidu-pan 服务器卡密
    if (shortCardPattern.hasMatch(code)) {
      _currentBaseUrl = _shortCardBaseUrl;
      return true;
    }

    // 卡密格式不正确
    return false;
  }

  /// 退出登录时重置后端
  static void resetBackend() {
    _currentBaseUrl = defaultBaseUrl;
  }

  /// 统一拼接 API 接口地址

  /// 错误日志上报接口
  static String get errorLogUrl =>
      '$baseUrl/api/app/error_log';

  /// 版本检查接口
  static String get versionUrl =>
      '$baseUrl/api/system/version';

  /// 用户卡密接口
  static String get userCardUrl =>
      '$baseUrl/api/user/card';
}