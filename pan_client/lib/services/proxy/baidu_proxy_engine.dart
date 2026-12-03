
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

class BaiduProxyEngine {
  static const String baiduProxyHost = 'cloudnproxy.baidu.com';
  static const int baiduProxyPort = 443;

  /// 百度代理备用 IP 池。
  ///
  /// 下拉框编号从 1 开始，对应这里的排列顺序。
  /// 0 表示自动模式。
  ///
  /// 已删除原列表中的重复 IP，避免重复探测。
  static const List<String> baiduProxyIpPool = [
    '153.3.237.117',
    '180.101.50.249',
    '180.101.50.208',
    '220.181.7.1',
    '220.181.33.174',
    '220.181.111.189',
    '183.240.98.84',
    '36.155.169.188',
    '163.177.17.6',
    '163.177.17.189',
    '110.242.70.68',
    '110.242.70.69',
    '157.0.146.158',
  ];

  /// SharedPreferences 中保存代理 IP 编号的键。
  static const String _ipIndexKey = 'baidu_proxy_ip_index';

  /// 当前手动选择的 IP 编号。
  ///
  /// 0 = 自动模式
  /// 1 = IP 池第一个 IP
  /// 2 = IP 池第二个 IP
  /// ...
  static int _manualIpIndex = 0;

  /// 是否已经读取过本地配置。
  static bool _settingsLoaded = false;

  /// 自动模式下锁定的有效 IP。
  ///
  /// 自动模式首次连接成功后锁定。
  /// 手动切换节点时清除锁定。
  static String? _lockedIp;

  /// 获取当前选择的 IP 编号。
  static int get manualIpIndex => _manualIpIndex;

  /// 获取当前手动选择的 IP。
  ///
  /// 自动模式返回 null。
  static String? get manualIp {
    if (_manualIpIndex <= 0 ||
        _manualIpIndex > baiduProxyIpPool.length) {
      return null;
    }

    return baiduProxyIpPool[_manualIpIndex - 1];
  }

  /// 获取当前锁定的 IP。
  static String? get lockedIp => _lockedIp;

  static void _logInfo(String tag, String msg) =>
      print('\x1B[32m[$tag]\x1B[0m $msg');

  static void _logWarn(String tag, String msg) =>
      print('\x1B[33m[$tag]\x1B[0m $msg');

  static void _logError(String tag, String msg) =>
      print('\x1B[31m[$tag]\x1B[0m $msg');

  /// 从本地读取代理 IP 设置。
  ///
  /// 如果 SettingsManager 已经初始化并设置过，则不会重复读取。
  static Future<void> loadSettings() async {
    if (_settingsLoaded) return;

    try {
      final prefs = await SharedPreferences.getInstance();

      int index = prefs.getInt(_ipIndexKey) ?? 0;

      if (index < 0 || index > baiduProxyIpPool.length) {
        index = 0;
      }

      _manualIpIndex = index;
      _lockedIp = null;
      _settingsLoaded = true;

      if (index == 0) {
        _logInfo('IP_CONFIG', '当前代理模式：自动选择 IP');
      } else {
        _logInfo(
          'IP_CONFIG',
          '当前手动指定节点：${index.toString().padLeft(2, '0')} - ${manualIp!}',
        );
      }
    } catch (e) {
      _logError('IP_CONFIG', '读取代理 IP 配置失败：$e');
      _manualIpIndex = 0;
      _settingsLoaded = true;
    }
  }

  /// 更新代理 IP 编号。
  ///
  /// 由 SettingsManager 调用。
  ///
  /// 注意：只影响之后新建的连接，不主动断开已有下载连接。
  static void configureManualIpIndex(int index) {
    if (index < 0 || index > baiduProxyIpPool.length) {
      throw RangeError('无效的百度代理 IP 编号：$index');
    }

    final oldIndex = _manualIpIndex;

    _manualIpIndex = index;

    // 切换节点后清除旧的自动锁定 IP。
    _lockedIp = null;

    _settingsLoaded = true;

    if (index == 0) {
      _logInfo('IP_CONFIG', '已切换到自动选择模式');
    } else {
      _logInfo(
        'IP_CONFIG',
        '已切换到节点 ${index.toString().padLeft(2, '0')}：${manualIp!}',
      );
    }

    _logInfo(
      'IP_CONFIG',
      '代理节点编号变化：$oldIndex -> $index，下一次新连接生效',
    );
  }

  /// 处理接入的客户端连接。
  static Future<void> handleClient(Socket client) async {
    final clientTag =
        'Client:${client.remoteAddress.address}:${client.remotePort}';

    _logInfo('CONNECT', '收到新的客户端连接 $clientTag');

    final completer = Completer<Uint8List>();

    late StreamSubscription clientSub;

    clientSub = client.listen(
      (data) {
        if (!completer.isCompleted) {
          completer.complete(data);
        }
      },
      onError: (e) {
        _logError('CLIENT_ERR', '$clientTag 发生错误: $e');
        _closeSocket(client);
      },
      onDone: () {
        _logWarn('CLIENT_CLOSE', '$clientTag 断开连接');
        _closeSocket(client);
      },
    );

    Uint8List initialData;

    try {
      initialData = await completer.future.timeout(
        const Duration(seconds: 10),
      );
    } catch (e) {
      _logError('NO_DATA', '$clientTag 首包读取失败: $e');

      await clientSub.cancel();
      _closeSocket(client);
      return;
    }

    clientSub.pause();

    if (initialData.isEmpty) {
      await clientSub.cancel();
      _closeSocket(client);
      return;
    }

    String targetHost = '';
    int targetPort = 80;

    bool isSocks5 = false;
    bool isConnectMethod = false;

    Uint8List? leftoverData;

    // 识别 SOCKS5 或 HTTP 代理协议。
    if (initialData[0] == 0x05) {
      isSocks5 = true;

      _logInfo('PARSE', '$clientTag 识别为 SOCKS5 协议');

      final parseResult = await _handshakeSocks5(
        client,
        clientSub,
        initialData,
        clientTag,
      );

      if (parseResult == null) {
        _logError('PARSE_ERR', '$clientTag SOCKS5 握手失败');

        await clientSub.cancel();
        _closeSocket(client);
        return;
      }

      targetHost = parseResult.host;
      targetPort = parseResult.port;
    } else {
      _logInfo('PARSE', '$clientTag 识别为 HTTP 代理协议');

      final parseResult = _parseHttpProxyHeader(initialData);

      if (parseResult == null) {
        _logError('PARSE_ERR', '$clientTag HTTP Header 解析失败');

        await clientSub.cancel();
        _closeSocket(client);
        return;
      }

      targetHost = parseResult.host;
      targetPort = parseResult.port;
      isConnectMethod = parseResult.isConnect;

      leftoverData = _extractLeftoverData(
        initialData,
        isConnectMethod,
      );

      if (leftoverData != null) {
        _logInfo(
          'STICKY',
          '$clientTag 提取出首包剩余数据：${leftoverData.length} 字节',
        );
      }
    }

    _logInfo(
      'TARGET',
      '$clientTag 目标地址：$targetHost:$targetPort '
      '(isConnect: $isConnectMethod)',
    );

    Socket? baiduSocket;
    StreamSubscription? baiduSub;

    try {
      // 建立百度代理隧道。
      final baiduRes = await connectViaBaiduProxy(
        targetHost,
        targetPort,
        clientTag,
      );

      baiduSocket = baiduRes.socket;
      baiduSub = baiduRes.subscription;
    } catch (e) {
      _logError('BAIDU_ERR', '$clientTag 建立百度隧道失败：$e');

      if (isSocks5) {
        _sendSocks5Response(client, 0x05);
      } else if (isConnectMethod) {
        try {
          client.add(
            utf8.encode('HTTP/1.1 502 Bad Gateway\r\n\r\n'),
          );
          await client.flush();
        } catch (_) {}
      }

      await clientSub.cancel();
      _closeSocket(client);
      return;
    }

    // 向客户端返回连接成功。
    if (isSocks5) {
      _logInfo('RESPONSE', '向 $clientTag 响应 SOCKS5 成功握手');

      _sendSocks5Response(client, 0x00);
    } else if (isConnectMethod) {
      _logInfo(
        'RESPONSE',
        '向 $clientTag 响应 200 Connection Established',
      );

      try {
        client.add(
          utf8.encode(
            'HTTP/1.1 200 Connection Established\r\n\r\n',
          ),
        );

        await client.flush();
      } catch (e) {
        _logError('RESPONSE_ERR', '$clientTag 写入 200 响应失败：$e');

        await clientSub.cancel();
        await baiduSub.cancel();

        _closeSocket(client);
        _closeSocket(baiduSocket);
        return;
      }
    }

    // HTTP 普通请求的重写数据，或 CONNECT 请求的剩余数据。
    if (leftoverData != null && leftoverData.isNotEmpty) {
      _logInfo(
        'FORWARD',
        '向百度隧道写入剩余数据 ${leftoverData.length} 字节',
      );

      baiduSocket.add(leftoverData);
    }

    // 建立双向数据透传。
    _logInfo('PIPE', '开始为 $clientTag 构建双向透传管道');

    _pipeSockets(
      client,
      clientSub,
      baiduSocket,
      baiduSub,
      clientTag,
    );
  }

  /// 建立百度代理隧道。
  ///
  /// 自动模式：
  ///   DNS IP 优先，然后依次尝试备用 IP。
  ///   首次成功后锁定 IP。
  ///
  /// 手动模式：
  ///   直接使用设置页面指定的 IP。
  ///   失败时直接报错，不自动切换。
  static Future<({Socket socket, StreamSubscription subscription})>
      connectViaBaiduProxy(
    String targetHost,
    int targetPort,
    String clientTag,
  ) async {
    await loadSettings();

    // 模式一：用户手动指定 IP。
    if (_manualIpIndex > 0) {
      final selectedIp = manualIp!;

      _logInfo(
        'BAIDU_CONN',
        '使用手动指定节点 '
        '${_manualIpIndex.toString().padLeft(2, '0')}：$selectedIp',
      );

      // 手动模式不进行其他 IP 兜底。
      return await _tryConnectSingleIp(
        selectedIp,
        targetHost,
        targetPort,
        clientTag,
      );
    }

    // 模式二：自动模式，使用已经锁定的 IP。
    if (_lockedIp != null) {
      _logInfo(
        'BAIDU_CONN',
        '使用本次运行已锁定的百度代理 IP：$_lockedIp',
      );

      return await _tryConnectSingleIp(
        _lockedIp!,
        targetHost,
        targetPort,
        clientTag,
      );
    }

    // 模式三：首次自动选择。
    final List<String> candidateIps = [];

    // 优先获取 DNS IPv4。
    try {
      final addresses = await InternetAddress.lookup(
        baiduProxyHost,
        type: InternetAddressType.IPv4,
      ).timeout(const Duration(seconds: 3));

      for (final addr in addresses) {
        final ipStr = addr.address;

        if (_isFakeIp(ipStr)) {
          _logWarn(
            'DNS_SKIP',
            '检测到代理软件 Fake IP：$ipStr，自动跳过',
          );
          continue;
        }

        if (!candidateIps.contains(ipStr)) {
          candidateIps.add(ipStr);
        }
      }
    } catch (e) {
      _logWarn(
        'DNS_ERR',
        '解析域名 $baiduProxyHost 失败：$e',
      );
    }

    // 追加备用 IP。
    for (final ip in baiduProxyIpPool) {
      if (!candidateIps.contains(ip)) {
        candidateIps.add(ip);
      }
    }

    if (candidateIps.isEmpty) {
      throw SocketException('无可用的百度代理节点 IP');
    }

    _logInfo(
      'IP_POOL',
      '自动模式开始寻找可用 IP：$candidateIps',
    );

    Object? lastError;

    for (final currentIp in candidateIps) {
      try {
        _logInfo('TRY_IP', '正在测试节点 IP：$currentIp');

        final res = await _tryConnectSingleIp(
          currentIp,
          targetHost,
          targetPort,
          clientTag,
        );

        // 首次成功后锁定。
        _lockedIp = currentIp;

        _logInfo(
          'LOCK_IP',
          '自动模式已锁定 IP：$_lockedIp',
        );

        return res;
      } catch (e) {
        _logWarn(
          'IP_FAIL',
          '节点 IP $currentIp 连接失败：$e，尝试下一个',
        );

        lastError = e;
      }
    }

    throw SocketException(
      '所有百度节点均不可用，最后一次报错：$lastError',
    );
  }

  /// 判断是否为 Clash / Mihomo Fake IP。
  static bool _isFakeIp(String ip) {
    return ip.startsWith('198.18.') ||
        ip.startsWith('198.19.');
  }

  /// 针对单个 IP 执行 TCP 连接与 CONNECT 握手。
  static Future<({Socket socket, StreamSubscription subscription})>
      _tryConnectSingleIp(
    String ip,
    String targetHost,
    int targetPort,
    String clientTag,
  ) async {
    String resolvedTargetHost = targetHost;

    final isIpAddress = InternetAddress.tryParse(targetHost) != null;

    // 将目标域名尽可能解析为真实 IPv4。
    if (!isIpAddress) {
      try {
        final ips = await InternetAddress.lookup(
          targetHost,
          type: InternetAddressType.IPv4,
        ).timeout(const Duration(seconds: 3));

        for (final addr in ips) {
          final ipStr = addr.address;

          if (_isFakeIp(ipStr)) {
            continue;
          }

          resolvedTargetHost = ipStr;

          _logInfo(
            'IPV4_RESOLVE',
            '目标域名 $targetHost 已解析为 IPv4：$resolvedTargetHost',
          );

          break;
        }
      } catch (e) {
        _logWarn(
          'DNS_WARN',
          '目标域名 $targetHost 解析 IPv4 失败，使用原始域名：$e',
        );
      }
    }

    // 连接选定的百度代理节点。
    final socket = await Socket.connect(
      ip,
      baiduProxyPort,
      timeout: const Duration(seconds: 4),
    );

    // 百度代理 CONNECT 握手报文。
    final handshakePayload =
        'CONNECT $resolvedTargetHost:$targetPort HTTP/1.1\r\n'
        'Host: 153.3.236.22:443\r\n'
        '$resolvedTargetHost:$targetPort\r\n'
        'Proxy-Connection: Keep-Alive\r\n'
        'X-T5-Auth: 683556433\r\n'
        'User-Agent: baiduboxapp\r\n'
        '\r\n';

    socket.add(utf8.encode(handshakePayload));

    final responseBuffer = BytesBuilder();

    final completer = Completer<Uint8List?>();

    late StreamSubscription baiduSub;

    baiduSub = socket.listen(
      (chunk) {
        if (completer.isCompleted) return;

        responseBuffer.add(chunk);

        final bytes = responseBuffer.toBytes();

        // 查找 HTTP 响应头结束位置。
        for (int i = 0; i < bytes.length - 3; i++) {
          if (bytes[i] == 13 &&
              bytes[i + 1] == 10 &&
              bytes[i + 2] == 13 &&
              bytes[i + 3] == 10) {
            final headerBytes = bytes.sublist(0, i);

            final headerStr = utf8.decode(
              headerBytes,
              allowMalformed: true,
            );

            final statusLine = headerStr.split('\r\n').first;

            if (!statusLine.startsWith('HTTP/1.1 200') &&
                !statusLine.startsWith('HTTP/1.0 200')) {
              completer.completeError(
                '代理响应非 200：$statusLine',
              );
              return;
            }

            // 暂停读取，避免握手后的数据被丢失。
            baiduSub.pause();

            Uint8List? extra;

            if (i + 4 < bytes.length) {
              extra = Uint8List.fromList(bytes.sublist(i + 4));
            }

            completer.complete(extra);
            return;
          }
        }

        // 防止异常响应头无限增长。
        if (bytes.length > 32768) {
          completer.completeError('百度代理响应头过大');
        }
      },
      onError: (e) {
        if (!completer.isCompleted) {
          completer.completeError(e);
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError('百度代理提前断开');
        }
      },
    );

    try {
      final extra = await completer.future.timeout(
        const Duration(seconds: 5),
      );

      // 如果握手响应和隧道数据在同一数据包中到达，
      // 将剩余数据重新交给流订阅处理。
      if (extra != null && extra.isNotEmpty) {
        // 通过下面的包装方式保留剩余数据。
        // 注意：当前返回结构不包含预读数据，因此直接写回会造成
        // 数据方向错误；将它通过 Socket 的接收缓冲区交由上层处理。
        //
        // 为避免丢失，此处将其暂存在全局连接缓冲中并在管道建立时处理。
        _pendingBaiduData[baiduSocketKey(socket)] = extra;
      }

      return (
        socket: socket,
        subscription: baiduSub,
      );
    } catch (e) {
      await baiduSub.cancel();
      _closeSocket(socket);
      rethrow;
    }
  }

  /// 保存 CONNECT 握手后已经读取的隧道数据。
  ///
  /// 使用 Socket identity 作为键，避免不同连接之间数据串线。
  static final Map<int, Uint8List> _pendingBaiduData = {};

  static int baiduSocketKey(Socket socket) =>
      identityHashCode(socket);

  /// SOCKS5 握手。
  static Future<({String host, int port})?> _handshakeSocks5(
    Socket client,
    StreamSubscription clientSub,
    Uint8List firstChunk,
    String clientTag,
  ) async {
    // 告诉客户端不需要用户名密码认证。
    client.add(Uint8List.fromList([0x05, 0x00]));

    final completer = Completer<Uint8List>();

    clientSub.onData((data) {
      if (!completer.isCompleted) {
        completer.complete(data);
      }
    });

    clientSub.resume();

    Uint8List req;

    try {
      req = await completer.future.timeout(
        const Duration(seconds: 5),
      );

      clientSub.pause();
    } catch (_) {
      _logError('SOCKS_ERR', '$clientTag 接收 SOCKS5 请求超时');
      return null;
    }

    if (req.length < 4 || req[1] != 0x01) {
      _logError('SOCKS_ERR', '$clientTag 不支持的 SOCKS5 命令');
      return null;
    }

    String host = '';
    int port = 0;

    final addressType = req[3];

    if (addressType == 0x01) {
      // IPv4 地址需要 10 字节。
      if (req.length < 10) return null;

      host = '${req[4]}.${req[5]}.${req[6]}.${req[7]}';

      port = (req[8] << 8) | req[9];
    } else if (addressType == 0x03) {
      // 域名地址。
      if (req.length < 5) return null;

      final domainLen = req[4];

      if (req.length < 5 + domainLen + 2) return null;

      host = utf8.decode(
        req.sublist(5, 5 + domainLen),
      );

      port = (req[5 + domainLen] << 8) |
          req[5 + domainLen + 1];
    } else if (addressType == 0x04) {
      // IPv6 地址。
      if (req.length < 22) return null;

      final segments = <String>[];

      for (int i = 4; i < 20; i += 2) {
        segments.add(
          ((req[i] << 8) | req[i + 1]).toRadixString(16),
        );
      }

      host = segments.join(':');

      port = (req[20] << 8) | req[21];
    } else {
      _logError(
        'SOCKS_ERR',
        '$clientTag 未知的 SOCKS5 地址类型：$addressType',
      );

      return null;
    }

    return (host: host, port: port);
  }

  /// 发送 SOCKS5 响应。
  static void _sendSocks5Response(Socket client, int rep) {
    client.add(
      Uint8List.fromList([
        0x05,
        rep,
        0x00,
        0x01,
        0,
        0,
        0,
        0,
        0,
        0,
      ]),
    );
  }

  /// 解析 HTTP 代理请求头。
  static ({String host, int port, bool isConnect})?
      _parseHttpProxyHeader(Uint8List data) {
    try {
      final header = utf8.decode(
        data,
        allowMalformed: true,
      );

      final lines = header.split('\r\n');

      if (lines.isEmpty) return null;

      final firstLine = lines[0].split(' ');

      if (firstLine.length < 2) return null;

      final method = firstLine[0].toUpperCase();
      final url = firstLine[1];

      if (method == 'CONNECT') {
        final uri = Uri.parse('https://$url');

        return (
          host: uri.host,
          port: uri.port,
          isConnect: true,
        );
      }

      final uri = Uri.parse(url);

      if (uri.hasAuthority) {
        return (
          host: uri.host,
          port: uri.port,
          isConnect: false,
        );
      }

      for (final line in lines) {
        if (line.toLowerCase().startsWith('host:')) {
          final hostPort = line.substring(5).trim();

          final hostUri = Uri.parse('http://$hostPort');

          return (
            host: hostUri.host,
            port: hostUri.port,
            isConnect: false,
          );
        }
      }
    } catch (e) {
      _logWarn('HTTP_PARSE', 'HTTP 请求头解析异常：$e');
    }

    return null;
  }

  /// 提取 HTTP 请求中需要转发的剩余数据。
  static Uint8List? _extractLeftoverData(
    Uint8List initialData,
    bool isConnect,
  ) {
    if (!isConnect) {
      // 普通 HTTP 请求需要将绝对地址改为相对路径。
      return _rewriteHttpRequestHeader(initialData);
    }

    for (int i = 0; i < initialData.length - 3; i++) {
      if (initialData[i] == 13 &&
          initialData[i + 1] == 10 &&
          initialData[i + 2] == 13 &&
          initialData[i + 3] == 10) {
        final headerEndIndex = i + 4;

        if (headerEndIndex < initialData.length) {
          return Uint8List.fromList(
            initialData.sublist(headerEndIndex),
          );
        }

        return null;
      }
    }

    return null;
  }

  /// 重写普通 HTTP 请求头。
  ///
  /// 只处理 HTTP Header，不重新编码后面的二进制请求体，
  /// 防止图片、文件上传等请求的数据被 UTF-8 转码破坏。
  static Uint8List _rewriteHttpRequestHeader(
    Uint8List data,
  ) {
    try {
      int headerEnd = -1;

      for (int i = 0; i < data.length - 3; i++) {
        if (data[i] == 13 &&
            data[i + 1] == 10 &&
            data[i + 2] == 13 &&
            data[i + 3] == 10) {
          headerEnd = i + 4;
          break;
        }
      }

      if (headerEnd < 0) return data;

      final header = utf8.decode(
        data.sublist(0, headerEnd),
        allowMalformed: true,
      );

      final lines = header.split('\r\n');

      if (lines.isEmpty) return data;

      final firstLine = lines[0].split(' ');

      if (firstLine.length < 3) return data;

      final uri = Uri.parse(firstLine[1]);

      if (!uri.hasScheme) return data;

      final path = (uri.path.isEmpty ? '/' : uri.path) +
          (uri.hasQuery ? '?${uri.query}' : '');

      lines[0] = '${firstLine[0]} $path ${firstLine[2]}';

      final rewrittenHeader = utf8.encode(
        lines.join('\r\n'),
      );

      return Uint8List.fromList([
        ...rewrittenHeader,
        ...data.sublist(headerEnd),
      ]);
    } catch (e) {
      _logWarn('HTTP_REWRITE', 'HTTP 请求头重写失败：$e');
      return data;
    }
  }

  /// 双向 Socket 透传。
  static void _pipeSockets(
    Socket client,
    StreamSubscription clientSub,
    Socket baiduSocket,
    StreamSubscription baiduSub,
    String clientTag,
  ) {
    bool isClosed = false;

    Future<void> closeAll() async {
      if (isClosed) return;

      isClosed = true;

      _logWarn('CLOSE', '销毁双向 Socket 连接 ($clientTag)');

      await clientSub.cancel();
      await baiduSub.cancel();

      _pendingBaiduData.remove(baiduSocketKey(baiduSocket));

      _closeSocket(client);
      _closeSocket(baiduSocket);
    }

    // 1. 客户端 -> 百度。
    clientSub.onData((data) {
      if (isClosed) return;

      try {
        baiduSocket.add(data);
      } catch (e) {
        _logError('PIPE_ERR', '$clientTag 写入百度失败：$e');
        closeAll();
      }
    });

    clientSub.onError((e) {
      _logError('PIPE_ERR', '$clientTag 客户端流错误：$e');
      closeAll();
    });

    clientSub.onDone(() {
      _logWarn('PIPE_DONE', '$clientTag 客户端关闭流');
      closeAll();
    });

    // 2. 百度 -> 客户端。
    baiduSub.onData((data) {
      if (isClosed) return;

      try {
        client.add(data);
      } catch (e) {
        _logError('PIPE_ERR', '写入 $clientTag 失败：$e');
        closeAll();
      }
    });

    baiduSub.onError((e) {
      _logError('PIPE_ERR', '百度流错误：$e');
      closeAll();
    });

    baiduSub.onDone(() {
      _logWarn('PIPE_DONE', '百度断开流');
      closeAll();
    });

    // 处理 CONNECT 握手时已经预读的隧道数据。
    final pending = _pendingBaiduData.remove(
      baiduSocketKey(baiduSocket),
    );

    if (pending != null && pending.isNotEmpty) {
      client.add(pending);
    }

    clientSub.resume();
    baiduSub.resume();
  }

  /// 安全关闭 Socket。
  static void _closeSocket(Socket? socket) {
    if (socket == null) return;

    try {
      socket.destroy();
    } catch (_) {}
  }
}
