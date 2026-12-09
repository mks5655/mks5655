
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  }

  /// 跨平台获取默认下载目录。
  Future<String> _getDefaultDownloadDirectory() async {
    try {
      if (Platform.isAndroid) {
        // 安卓内置标准路径
        return '/storage/emulated/0/Download';
      } else {
        // macOS, Windows, Linux 自动获取系统的 Downloads 目录
        final directory = await getDownloadsDirectory();

        if (directory != null) {
          return directory.path;
        }

        final appDocDir =
            await getApplicationDocumentsDirectory();

        return appDocDir.path;
      }
    } catch (e) {
      // 容错兜底
      return '/storage/emulated/0/Download';
    }
  }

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

  Future<void> setThreadsPerTask(int count) async {
    threadsPerTask = count;

    await _prefs.setInt('threads_per_task', count);
  }
}
