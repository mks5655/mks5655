import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;

import '../settings/settings_manager.dart';
import '../download/download_manager.dart';
import '../services/proxy/baidu_proxy_engine.dart';
import 'login_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _settings = SettingsManager.instance;

  /// 防止用户连续操作时重复提交设置。
  bool _savingProxyIp = false;

  static const _titleStyle = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w500,
    height: 1.35,
  );

  static TextStyle _subtitleStyle(BuildContext context) => TextStyle(
        fontSize: 12.5,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.35,
      );

  /// 选择或修改下载目录。
  ///
  /// Windows、macOS、Linux 使用系统目录选择器；
  /// 选择成功后会保存路径，并标记首次目录选择已经完成。
  ///
  /// 安卓端不会调用此方法（设置项已禁用）。
  Future<void> _pickDirectory() async {
    try {
      final selectedDirectory = await FilePicker.getDirectoryPath(
        dialogTitle: '选择下载保存目录',
      );

      // 用户取消时，不修改当前设置。
      if (selectedDirectory == null || selectedDirectory.trim().isEmpty) {
        return;
      }

      await _settings.setDownloadPath(selectedDirectory);

      if (!mounted) return;

      setState(() {});

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('下载保存目录已更新'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('选择下载目录失败：$e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  /// 修改百度代理 IP。
  Future<void> _changeProxyIp(int? index) async {
    if (index == null || _savingProxyIp) return;

    if (index == _settings.baiduProxyIpIndex) return;

    setState(() {
      _savingProxyIp = true;
    });

    try {
      await _settings.setBaiduProxyIpIndex(index);

      if (!mounted) return;

      setState(() {});

    final message = index == 0
        ? '已切换到自动选择路线'
        : '已切换到路线 ${index.toString().padLeft(2, '0')}';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$message，暂停再继续下载后生效'),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('保存代理 IP 设置失败：$e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _savingProxyIp = false;
        });
      }
    }
  }

  /// 统一包装右侧下拉框，提升视觉一致性和点击手感。
  Widget _buildDropdownContainer({required Widget child}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: child,
      ),
    );
  }

  /// 构建路线下拉菜单（仅显示数字编号，不显示 IP）。
  Widget _buildProxyIpSetting(BuildContext context) {
    final ipPool = BaiduProxyEngine.baiduProxyIpPool;
    final selectedIndex = _settings.baiduProxyIpIndex;
    final formattedIndex = selectedIndex.toString().padLeft(2, '0');

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      title: const Text('路线', style: _titleStyle),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          selectedIndex == 0 ? '当前模式：自动选择' : '当前路线：$formattedIndex',
          style: _subtitleStyle(context),
        ),
      ),
      trailing: _savingProxyIp
          ? const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : _buildDropdownContainer(
              child: DropdownButton<int>(
                value: selectedIndex,
                borderRadius: BorderRadius.circular(10),
                hint: const Text('选择'),
                items: [
                  const DropdownMenuItem<int>(
                    value: 0,
                    child: Text('自动模式', style: TextStyle(fontSize: 13.5)),
                  ),
                  ...List.generate(
                    ipPool.length,
                    (index) {
                      final nodeIndex = index + 1;
                      return DropdownMenuItem<int>(
                        value: nodeIndex,
                        child: Text(
                          nodeIndex.toString().padLeft(2, '0'),
                          style: const TextStyle(fontSize: 13.5),
                        ),
                      );
                    },
                  ),
                ],
                onChanged: _changeProxyIp,
              ),
            ),
    );
  }

  /// 退出登录。
  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('提示'),
        content: const Text(
          '确定要退出当前登录并清除卡密吗？'
          '退出后将暂停所有下载任务。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              '退出',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    await DownloadManager.instance.pauseAll();

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('saved_card_code');

    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) => const LoginPage(),
      ),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    /// 安卓端不允许修改下载路径。
    final bool isAndroid = Platform.isAndroid;

    return Scaffold(
      appBar: AppBar(
        title: const Text('下载设置'),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        children: [
          // ==============================
          // 下载保存路径
          // ==============================
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            title: const Text('默认保存路径', style: _titleStyle),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    // 下载器当前设置的基础目录，最终文件夹名称仍由下载逻辑处理。
                    p.join(_settings.downloadPath, '我的文件'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  if (isAndroid) ...[
                    const SizedBox(height: 4),
                    Text(
                      '安卓端使用系统默认下载目录，不可修改',
                      style: _subtitleStyle(context),
                    ),
                  ],
                ],
              ),
            ),
            trailing: Icon(
              isAndroid ? Icons.lock_outline : Icons.folder_open,
              color: isAndroid
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : null,
            ),
            // 安卓端禁用点击，避免打开系统目录选择器。
            onTap: isAndroid ? null : _pickDirectory,
          ),

          const Divider(height: 24),

          // ==============================
          // 百度代理 IP 节点
          // ==============================
          _buildProxyIpSetting(context),

          const Divider(height: 24),

          // ==============================
          // 同时下载任务数
          // ==============================
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            title: const Text('同时下载任务数', style: _titleStyle),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${_settings.maxConcurrent} 个任务',
                style: _subtitleStyle(context),
              ),
            ),
            trailing: _buildDropdownContainer(
              child: DropdownButton<int>(
                value: _settings.maxConcurrent,
                borderRadius: BorderRadius.circular(10),
                items: [1, 2, 3]
                    .map(
                      (e) => DropdownMenuItem<int>(
                        value: e,
                        child: Text('$e'),
                      ),
                    )
                    .toList(),
                onChanged: (val) async {
                  if (val != null) {
                    await _settings.setMaxConcurrent(val);
                    if (mounted) {
                      setState(() {});
                    }
                  }
                },
              ),
            ),
          ),

          const SizedBox(height: 8),

          // ==============================
          // 单任务分段线程数
          // ==============================
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            title: const Text('单任务分段线程数', style: _titleStyle),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${_settings.threadsPerTask} 线程',
                style: _subtitleStyle(context),
              ),
            ),
            trailing: _buildDropdownContainer(
              child: DropdownButton<int>(
                value: _settings.threadsPerTask,
                borderRadius: BorderRadius.circular(10),
                items: [1, 2, 3]
                    .map(
                      (e) => DropdownMenuItem<int>(
                        value: e,
                        child: Text('$e'),
                      ),
                    )
                    .toList(),
                onChanged: (val) async {
                  if (val != null) {
                    await _settings.setThreadsPerTask(val);
                    if (mounted) {
                      setState(() {});
                    }
                  }
                },
              ),
            ),
          ),

          const SizedBox(height: 36),

          // ==============================
          // 退出登录
          // ==============================
          Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SizedBox(
                width: double.infinity,
                height: 44,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade50,
                    foregroundColor: Colors.red,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: Colors.red.shade200),
                    ),
                  ),
                  onPressed: _logout,
                  icon: const Icon(Icons.logout, size: 18),
                  label: const Text(
                    '退出登录',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}