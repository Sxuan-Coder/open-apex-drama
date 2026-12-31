import 'dart:async';
import 'dart:io';

import 'diagnostic_log.dart';
import 'runtime_config.dart';
import 'watch_sync_service.dart';
import 'webdav_client.dart';

import '../data/remote/openhongguo_service.dart';

/// 网络请求的操作类别：进诊断日志时只能用枚举（不能存原始字符串），
/// 这里给出排查时需要区分的最小集合。
enum NetOp {
  /// 首页频道流。
  discover,

  /// 搜索结果页。
  search,

  /// 搜索联想词。
  suggest,

  /// 搜索页热词与猜你想搜。
  searchHome,

  /// 频道落地页（分类精选）。
  category,

  /// 筛选结果。
  filter,

  /// 筛选面板。
  filterPanel,

  /// 剧集详情。
  detail,

  /// 上新日历。
  newReleases,

  /// 分集列表。
  episodes,

  /// 播放取址。
  resolve,

  /// 弹幕。
  danmaku,

  /// 剧评与单集评论。
  comments,

  /// 评论楼中楼回复。
  commentReplies,

  /// WebDAV 同步。
  sync,
}

/// 网络错误的语义类别：值即落盘的枚举名，改名会改变历史日志的读法。
enum NetErrorKind {
  transport,
  anonymousLimited,
  deviceRejected,
  rateLimited,
  authRequired,
  challengeRequired,
  signerUnavailable,
  contentUnavailable,

  /// 服务端应答正常但列表为空（可能与门禁 / 地区策略有关）。
  empty,

  /// WebDAV 请求失败。
  webdav,

  /// 云端同步文档格式无法解析。
  format,
  unknown,
}

/// 把 `ApiException.code`（SDK 的 wire 码）映射成日志枚举。
NetErrorKind netErrorKindFromApiCode(String code) {
  switch (code) {
    case 'TRANSPORT':
      return NetErrorKind.transport;
    case 'ANONYMOUS_LIMITED':
      return NetErrorKind.anonymousLimited;
    case 'DEVICE_REJECTED':
      return NetErrorKind.deviceRejected;
    case 'RATE_LIMITED':
      return NetErrorKind.rateLimited;
    case 'AUTHENTICATION_REQUIRED':
      return NetErrorKind.authRequired;
    case 'CHALLENGE_REQUIRED':
      return NetErrorKind.challengeRequired;
    case 'SIGNER_UNAVAILABLE':
      return NetErrorKind.signerUnavailable;
    case 'CONTENT_UNAVAILABLE':
      return NetErrorKind.contentUnavailable;
    default:
      return NetErrorKind.unknown;
  }
}

/// 记一条网络层失败。字段刻意全部是枚举 / 布尔 / 数字：
/// 诊断日志不收原始错误文本，避免把链接或账号信息带进导出报告。
void recordNetError({required NetOp op, required Object error}) {
  final NetErrorKind kind;
  final bool retryable;
  int? status;
  switch (error) {
    case ApiException api:
      kind = netErrorKindFromApiCode(api.code);
      retryable = api.retryable;
    case WebDavException dav:
      kind = NetErrorKind.webdav;
      retryable = true;
      status = dav.statusCode;
    case WatchSyncFormatException _:
      kind = NetErrorKind.format;
      retryable = false;
    default:
      kind = NetErrorKind.unknown;
      retryable = false;
  }
  DiagnosticLog.instance.record('net_error', {
    'op': op,
    'kind': kind,
    'retryable': retryable,
    'status': ?status,
  });
}

/// 首页 feed 退回演示数据时记一条，kind 说明退回原因的类别。
void recordFeedFallback({required NetErrorKind kind}) {
  DiagnosticLog.instance.record('feed_fallback', {'kind': kind});
}

/// 列表首屏返回 0 条：服务端只是没有命中内容，不是网络故障。
/// 单独记一条，便于把「筛选无结果」和「筛选请求失败」分开统计。
void recordEmptyPage(NetOp op) {
  DiagnosticLog.instance.record('empty_page', {'op': op});
}

/// SDK 内容主机（与 openhongguo fork 的 protocol.Host 一致）：反馈探针
/// 的目标。fork 内部变更主机时需同步改这里，否则探针测错对象。
const String sdkApiHost = 'api5-normal-sinfonlinea.fqnovel.com';

/// 对单个主机做 DNS + HTTPS 根路径探活，返回一行结论。
///
/// 只回结论与异常类型名，不回地址细节或响应体：反馈文本可直接贴到
/// 公开 Issue。根路径大概率 404——能拿到任何 HTTP 状态码即证明
/// 传输层通，探针关心的是「连得上」而非业务结果。
Future<String> _defaultNetProbe(String host) async {
  final StringBuffer out = StringBuffer();
  try {
    final List<InternetAddress> addresses = await InternetAddress.lookup(
      host,
    ).timeout(const Duration(seconds: 5));
    out.write('dns=ok(${addresses.length})');
  } catch (error) {
    out.write('dns=fail(${error.runtimeType})');
  }
  final HttpClient client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);
  try {
    final HttpClientRequest request = await client
        .getUrl(Uri.parse('https://$host/'))
        .timeout(const Duration(seconds: 5));
    final HttpClientResponse response = await request.close().timeout(
      const Duration(seconds: 5),
    );
    await response.drain<void>();
    out.write(',https=${response.statusCode}');
  } catch (error) {
    out.write(',https=fail(${error.runtimeType})');
  } finally {
    client.close(force: true);
  }
  return '$host ${out.toString()}';
}

/// 汇总反馈用网络情况：代理环境变量是否存在（只报在不在，不报值）+
/// SDK 主机与签名服务主机的探活结论。
///
/// [prober] 可注入假探针供测试；生产走 [_defaultNetProbe]。
Future<String> summarizeNetwork({
  Future<String> Function(String host)? prober,
}) async {
  final Future<String> Function(String) probe = prober ?? _defaultNetProbe;
  final Map<String, String> env = Platform.environment;
  final List<String> lines = <String>[
    'proxy_env: http_proxy=${env.containsKey('http_proxy')} '
        'https_proxy=${env.containsKey('https_proxy')} '
        'HTTP_PROXY=${env.containsKey('HTTP_PROXY')} '
        'HTTPS_PROXY=${env.containsKey('HTTPS_PROXY')}',
  ];
  final List<String> hosts = <String>[
    sdkApiHost,
    Uri.parse(RuntimeConfig.defaultSignerUrl).host,
  ];
  for (final String host in hosts) {
    try {
      lines.add(await probe(host));
    } catch (error) {
      lines.add('$host probe=fail(${error.runtimeType})');
    }
  }
  return lines.join('\n');
}
