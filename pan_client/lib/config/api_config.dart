/// API 后端统一配置
///
/// 根据卡密格式自动选择对应的后端。
/// 登录成功后，整个应用使用当前选中的后端。
class ApiConfig {
  ApiConfig._();

  /// 固定以 AAAA 开头的四段卡密对应的后端（新域名）
  static const String _aaaaCardBaseUrl =
      'https://ten.mtd.dpdns.org';

  /// 四段卡密对应的后端
  static const String _longCardBaseUrl =
      'https://bd-pan.mtd.dpdns.org';

  /// 三段卡密对应的后端
  static const String _shortCardBaseUrl =
      'https://baidu-pan.mtd.dpdns.org';

  /// 默认后端：退出登录后恢复到这里
  static const String defaultBaseUrl = _shortCardBaseUrl;

  /// 当前正在使用的后端地址
  static String _currentBaseUrl = defaultBaseUrl;

  /// 获取当前 API 基础地址
  static String get baseUrl => _currentBaseUrl;

  /// 根据卡密格式选择后端
  ///
  /// 返回 true 表示识别成功并完成切换；
  /// 返回 false 表示卡密格式不正确。
  static bool selectBackendByCardCode(String cardCode) {
    final code = cardCode.trim().toUpperCase();

    // 固定以 AAAA 开头的四段卡密：AAAA-XXXX-XXXX-XXXX
    // 优先级最高，必须在普通四段卡密之前判断
    final aaaaCardPattern =
        RegExp(r'^AAAA(-[A-Z0-9]{4}){3}$');

    // 四段卡密：XXXX-XXXX-XXXX-XXXX
    final longCardPattern =
        RegExp(r'^[A-Z0-9]{4}(-[A-Z0-9]{4}){3}$');

    // 三段卡密：XXXX-XXXX-XXXX
    final shortCardPattern =
        RegExp(r'^[A-Z0-9]{4}(-[A-Z0-9]{4}){2}$');

    // 注意：AAAA 开头也是合法四段卡密，必须先匹配 AAAA 专属规则
    if (aaaaCardPattern.hasMatch(code)) {
      _currentBaseUrl = _aaaaCardBaseUrl;
      return true;
    }

    if (longCardPattern.hasMatch(code)) {
      _currentBaseUrl = _longCardBaseUrl;
      return true;
    }

    if (shortCardPattern.hasMatch(code)) {
      _currentBaseUrl = _shortCardBaseUrl;
      return true;
    }

    return false;
  }

  /// 退出登录时重置后端
  static void resetBackend() {
    _currentBaseUrl = defaultBaseUrl;
  }

  /// 统一拼接 API 接口地址
  static String get errorLogUrl =>
      '$baseUrl/api/app/error_log';

  static String get versionUrl =>
      '$baseUrl/api/system/version';

  static String get userCardUrl =>
      '$baseUrl/api/user/card';
}