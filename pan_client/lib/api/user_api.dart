
import 'package:dio/dio.dart';

import 'dio_client.dart';
import '../config/api_config.dart';
import '../models/file_response.dart';
import '../models/create_download_response.dart';

/// 用户接口管理类
///
/// 所有 API 请求统一使用 DioClient 中的 apiDio。
///
/// 后端根据卡密格式自动切换：
///
/// 四段卡密：
/// https://bd-pan.mtd.dpdns.org
///
/// 三段卡密：
/// https://baidu-pan.mtd.dpdns.org
///
/// 登录页面调用 ApiConfig.selectBackendByCardCode()
/// 和 DioClient().refreshBaseUrl() 后，
/// 本类的所有接口都会自动使用新的后端地址。
class UserApi {

  /// 获取全局统一的 Dio 请求实例。
  ///
  /// 注意：
  /// 不要在这里重新创建 Dio，否则可能绕过全局后端切换配置。
  final Dio _dio = DioClient().apiDio;

  /// 获取当前实际使用的后端地址。
  ///
  /// 这里使用动态 getter，而不是 static const，
  /// 因为后端地址会随着登录卡密格式发生变化。
  String get baseUrl => ApiConfig.baseUrl;

  // ==========================================================
  // 1. 获取用户卡密文件数据
  // ==========================================================

  /// 获取用户文件数据原始响应。
  ///
  /// GET /api/user/card
  ///
  /// 参数：
  /// code：用户卡密
  /// path：当前文件夹路径，可选
  Future<Response> getCardFiles(
    String code, {
    String? path,
  }) async {

    return await _dio.get(
      '/api/user/card',
      queryParameters: {
        'code': code,
        if (path != null) 'path': path,
      },
    );
  }

  /// 获取文件管理器数据。
  ///
  /// 将后端 JSON 响应转换为 FileResponse 模型。
  Future<FileResponse> getFiles(
    String code, {
    String? path,
  }) async {

    final response = await getCardFiles(
      code,
      path: path,
    );

    final data = response.data;

    // 检查后端是否返回错误。
    if (data is Map && data['error'] != null) {
      throw Exception(data['error']);
    }

    // 转换成文件响应模型。
    return FileResponse.fromJson(data);
  }

  // ==========================================================
  // 2. 添加分享链接
  // ==========================================================

  /// 添加百度网盘分享链接。
  ///
  /// POST /api/user/share
  ///
  /// 参数：
  /// code：用户卡密
  /// shareUrl：百度网盘分享链接
  /// pwd：分享提取码
  Future<Map<String, dynamic>> addShare({
    required String code,
    required String shareUrl,
    String pwd = '',
  }) async {

    final response = await _dio.post(
      '/api/user/share',
      data: {
        'code': code,
        'share_url': shareUrl,
        'pwd': pwd,
      },
    );

    final data = response.data;

    if (data is! Map) {
      throw Exception('添加分享链接失败：服务器返回格式错误');
    }

    return Map<String, dynamic>.from(data);
  }

  // ==========================================================
  // 3. 创建下载任务（旧版接口，保留兼容）
  // ==========================================================

  /// 创建下载任务并返回下载 URL。
  ///
  /// GET /download/create/{fs_id}/{card_id}
  ///
  /// 这是旧版接口，保留以兼容项目中仍在调用它的代码。
  Future<String> createDownload111({
    required String fsId,
    required int cardId,
    required String path,
    required String filename,
    required int size,
  }) async {

    final response = await _dio.get(
      '/download/create/$fsId/$cardId',
      queryParameters: {
        'path': path,
        'filename': filename,
        'size': size,
      },
    );

    final data = response.data;

    if (data is! Map) {
      throw Exception('创建下载失败：服务器返回格式错误');
    }

    if (data['error'] != null) {
      throw Exception(data['error']);
    }

    final url = data['url'];

    if (url == null || url.toString().isEmpty) {
      throw Exception('创建下载失败：没有返回下载地址');
    }

    return url.toString();
  }

  // ==========================================================
  // 4. 创建下载任务（新版接口）
  // ==========================================================

  /// 创建下载任务并获取百度网盘 dlink。
  ///
  /// GET /download/create/{fs_id}/{card_id}
  ///
  /// isApp：
  /// 是否为客户端请求，默认 1。
  Future<CreateDownloadResponse> createDownload({
    required String fsId,
    required int cardId,
    required String path,
    required String filename,
    required int size,
    int isApp = 1,
  }) async {

    final response = await _dio.get(
      '/download/create/$fsId/$cardId',
      queryParameters: {
        'path': path,
        'filename': filename,
        'size': size,
        'is_app': isApp,
      },
    );

    final data = response.data;

    print('创建下载响应：$data');

    if (data is! Map) {
      throw Exception('创建下载失败：服务器返回格式错误');
    }

    if (data['error'] != null) {
      throw Exception(data['error']);
    }

    return CreateDownloadResponse.fromJson(
      Map<String, dynamic>.from(data),
    );
  }

  // ==========================================================
  // 5. 刷新下载链接
  // ==========================================================

  /// 请求刷新百度网盘 dlink。
  ///
  /// GET /download/create/{fs_id}/{card_id}
  ///
  /// refresh = 1 表示请求后端刷新下载链接。
  Future<CreateDownloadResponse> refreshDlink({
    required String fsId,
    required int cardId,
    required String path,
    required String filename,
    required int size,
    int isApp = 1,
    int refresh = 1,
  }) async {

    final response = await _dio.get(
      '/download/create/$fsId/$cardId',
      queryParameters: {
        'path': path,
        'filename': filename,
        'size': size,
        'is_app': isApp,
        'refresh': refresh,
      },
    );

    final data = response.data;

    print('刷新下载链接响应：$data');

    if (data is! Map) {
      throw Exception('刷新下载链接失败：服务器返回格式错误');
    }

    if (data['error'] != null) {
      throw Exception(data['error']);
    }

    return CreateDownloadResponse.fromJson(
      Map<String, dynamic>.from(data),
    );
  }

  // ==========================================================
  // 6. 获取系统版本
  // ==========================================================

  /// 获取系统版本及强制更新信息。
  ///
  /// GET /api/system/version
  ///
  /// 兼容两种常见返回格式：
  ///
  /// 格式一：
  /// {
  ///   "latest_version": "1.1.0"
  /// }
  ///
  /// 格式二：
  /// {
  ///   "code": 200,
  ///   "data": {
  ///     "latest_version": "1.1.0"
  ///   }
  /// }
  Future<Map<String, dynamic>> getSystemVersion() async {

    final response = await _dio.get(
      '/api/system/version',
    );

    final data = response.data;

    // 检查后端错误响应。
    if (data is Map && data['error'] != null) {
      throw Exception(data['error']);
    }

    if (data is! Map) {
      throw Exception('获取版本信息失败：服务器返回格式错误');
    }

    // 兼容 data 嵌套结构。
    final result = data['data'] ?? data;

    if (result is Map) {
      return Map<String, dynamic>.from(result);
    }

    return {};
  }
}
