
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/proxy/baidu_proxy_engine.dart';

class SettingsManager {
  SettingsManager._internal();

  static final SettingsManager instance = SettingsManager._internal();

  late SharedPreferences _prefs;

  /// 默认下载目录。
  String downloadPath = '';

  /// 是否已经由用户主动选择过下载目录。
  ///
  /// false 表示这是首次下载，需要在创建下载任务前弹出目录选择器。
  /// 该状态会持久化保存，应用重启后不会重复弹窗。
  bool hasSelectedDownloadPath = false;

  /// 同时下载任务数。
  int maxConcurrent = 3;

  /// 单个下载任务的分段线程数。
  int threadsPerTask = 2;

  /// 百度代理 IP 编号。
  ///
  /// 0 = 自动选择
  /// 1 = IP 池第一个节点
  /// 2 = IP 池第二个节点
  /// ...
  int baiduProxyIpIndex = 0;

  /// 初始化设置。
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();

    // 1. 读取下载目录。
    final savedPath = _prefs.getString('download_path');

    if (savedPath != null && savedPath.isNotEmpty) {
      downloadPath = savedPath;
    } else {
      downloadPath = await _getDefaultDownloadDirectory();
    }

    // 读取用户是否已经主动选择过下载目录。
    // 兼容旧版本：旧版本没有 has_selected_download_path 字段，
    // 但如果此前保存过 download_path，就认为用户已经选择过目录，
    // 避免升级后无故再次弹出首次选择窗口。
    hasSelectedDownloadPath =
        _prefs.getBool('has_selected_download_path') ??
            (savedPath != null && savedPath.isNotEmpty);

    // 2. 读取下载任务设置。
    maxConcurrent = _prefs.getInt('max_concurrent') ?? 3;

    threadsPerTask = _prefs.getInt('threads_per_task') ?? 2;

    // 3. 读取百度代理 IP 编号。
    baiduProxyIpIndex =
        _prefs.getInt('baidu_proxy_ip_index') ?? 0;

    // 防止本地保存了无效编号。
    if (baiduProxyIpIndex < 0 ||
        baiduProxyIpIndex > BaiduProxyEngine.baiduProxyIpPool.length) {
      baiduProxyIpIndex = 0;

      await _prefs.setInt('baidu_proxy_ip_index', 0);
    }

    // 4. 将保存的代理 IP 设置同步到代理引擎。
    BaiduProxyEngine.configureManualIpIndex(
      baiduProxyIpIndex,
    );
  }

  /// 跨平台获取默认下载目录。
  Future<String> _getDefaultDownloadDirectory() async {
    try {
      if (Platform.isAndroid) {
        return '/storage/emulated/0/Download';
      } else {
        final directory = await getDownloadsDirectory();

        if (directory != null) {
          return directory.path;
        }

        final appDocDir =
            await getApplicationDocumentsDirectory();

        return appDocDir.path;
      }
    } catch (e) {
      return '/storage/emulated/0/Download';
    }
  }

  /// 修改下载目录。
  ///
  /// 用户在首次下载时选择目录，或者在设置页面手动修改目录，
  /// 都会通过这个方法保存，并将首次选择状态标记为已完成。
  Future<void> setDownloadPath(String path) async {
    final normalizedPath = path.trim();
    if (normalizedPath.isEmpty) {
      throw ArgumentError('下载目录不能为空');
    }

    // 先完成持久化，再更新内存状态，避免保存失败时误认为目录已选择。
    await _prefs.setString('download_path', normalizedPath);
    await _prefs.setBool('has_selected_download_path', true);

    downloadPath = normalizedPath;
    hasSelectedDownloadPath = true;
  }

  /// 修改最大并发下载任务数。
  Future<void> setMaxConcurrent(int count) async {
    maxConcurrent = count;

    await _prefs.setInt('max_concurrent', count);
  }

  /// 修改单任务分段线程数。
  Future<void> setThreadsPerTask(int count) async {
    threadsPerTask = count;

    await _prefs.setInt('threads_per_task', count);
  }

  /// 修改百度代理 IP 节点。
  ///
  /// index = 0：自动模式。
  /// index = 1 ~ N：手动选择对应 IP。
  ///
  /// 先保存设置，再同步给代理引擎。
  Future<void> setBaiduProxyIpIndex(int index) async {
    if (index < 0 ||
        index > BaiduProxyEngine.baiduProxyIpPool.length) {
      throw RangeError('无效的百度代理 IP 编号：$index');
    }

    baiduProxyIpIndex = index;

    await _prefs.setInt('baidu_proxy_ip_index', index);

    // 清除旧节点锁定，让下一次新连接使用新节点。
    BaiduProxyEngine.configureManualIpIndex(index);
  }
}
