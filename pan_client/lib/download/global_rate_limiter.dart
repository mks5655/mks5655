import 'dart:async';

/// 全局令牌桶限速器
/// 所有下载任务共享同一个实例，保证聚合速度不超过 maxBytesPerSecond。
class GlobalRateLimiter {
  GlobalRateLimiter._();
  static final GlobalRateLimiter instance = GlobalRateLimiter._();

  /// 全局上限，字节/秒。0 表示不限速。
  int maxBytesPerSecond = 11 * 1024 * 1024; // 默认 11MB/s，按需调整

  final Stopwatch _stopwatch = Stopwatch()..start();
  int _allowedBytes = 0;
  int _consumedBytes = 0;

  /// 申请 [bytes] 字节的发送额度，额度不足时等待。
  Future<void> acquire(int bytes) async {
    if (maxBytesPerSecond <= 0) return;

    _consumedBytes += bytes;

    while (true) {
      final elapsedMs = _stopwatch.elapsedMilliseconds;
      _allowedBytes = (elapsedMs * maxBytesPerSecond / 1000).floor();

      final debt = _consumedBytes - _allowedBytes;
      if (debt <= 0) return;

      final waitMs = (debt * 1000 / maxBytesPerSecond).ceil();
      await Future.delayed(Duration(milliseconds: waitMs.clamp(1, 1000)));
    }
  }

  /// 动态调整全局上限（设置页修改后调用）
  void setMaxBytesPerSecond(int bytesPerSecond) {
    maxBytesPerSecond = bytesPerSecond;
    _stopwatch.reset();
    _stopwatch.start();
    _allowedBytes = 0;
    _consumedBytes = 0;
  }
}