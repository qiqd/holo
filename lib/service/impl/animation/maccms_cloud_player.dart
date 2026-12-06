import 'dart:convert';

import 'package:holo/service/common_source_service.dart';
import 'package:holo/util/http_util.dart';
import 'package:holo/util/logger_util.dart';
import 'package:html/parser.dart';

/// 加密串来源模式
enum EncodedUrlSource {
  /// 内联 `var player_data = {...}` 的 `url` 字段
  playerData,

  /// 内联 `mac_url=unescape('%u7b2c1%u96c6%24...')`
  macUrl,

  /// 内联 iframe 的 `?url=` 参数
  iframe,
}

/// MacCMS + lfmpbr 云播放器通用实现基类
///
/// 该体系站点的播放链路为：
/// 1. 从播放页提取带站点前缀的加密串，来源有三种模式：
///    - `player_data`：内联 `var player_data = {...}` 的 `url` 字段
///    - `mac_url`：内联 `mac_url=unescape('%u7b2c1%u96c6%24...')`，`$` 分隔集名与加密串，`#` 分隔多集
///    - `iframe`：内联 iframe 的 `?url=<加密串>`
/// 2. 将加密串拼接为 `https://m3u8.lfmpbr.com:8443?url=<加密串>`
/// 3. 该播放器页内联输出 `var Vurl = '<真实地址>'`
/// 4. `Vurl` 为 `.m3u8` / `.mp4` 结尾时为标准播放地址，`xigua_` 等前缀为非标准源需过滤
/// 5. 当前加密串解析失败时，自动回退尝试候选列表中的其余加密串
abstract class MaccmsCloudPlayerSource extends CommonSourceService {
  MaccmsCloudPlayerSource({required super.rule});

  /// 云播放器地址前缀，默认使用 m3u8 线路
  String get playerHost => "https://m3u8.lfmpbr.com:8443";

  /// 播放页中提取加密串的 script 关键字
  String get playerDataKey => "player_data";

  /// 加密串来源模式
  EncodedUrlSource get encodedUrlSource => EncodedUrlSource.playerData;

  @override
  Future<String?> fetchVideoUrl(
    String episodeId,
    void Function(String) exceptionHandler,
  ) async {
    try {
      final candidates = await _fetchEncodedUrls(episodeId, exceptionHandler);
      if (candidates.isEmpty) {
        exceptionHandler('未获取到加密播放串');
        return null;
      }

      for (var i = 0; i < candidates.length; i++) {
        final encoded = candidates[i];
        if (encoded.isEmpty) continue;
        final m3u8Url = await _resolveM3u8(encoded, exceptionHandler);
        if (m3u8Url != null && m3u8Url.isNotEmpty) {
          return m3u8Url;
        }
        LoggerUtil.logger.w('加密串解析失败，尝试下一个候选 (${i + 1}/${candidates.length})');
      }

      exceptionHandler('未获取到有效的 m3u8 播放地址');
      return null;
    } catch (e) {
      LoggerUtil.logger.e('fetchVideoUrl error: $e');
      exceptionHandler(e.toString());
      return null;
    }
  }

  /// 从播放页提取加密串候选列表
  Future<List<String>> _fetchEncodedUrls(
    String episodeId,
    void Function(String) exceptionHandler,
  ) async {
    final viewUrl = episodeId.contains('http')
        ? episodeId
        : getBaseUrl() + episodeId;
    final res = await HttpUtil.createDio(
      referer: getBaseUrl(),
    ).get<String>(viewUrl);

    final html = res.data;
    if (html == null || html.isEmpty) {
      return [];
    }

    switch (encodedUrlSource) {
      case EncodedUrlSource.playerData:
        return _parsePlayerData(html);
      case EncodedUrlSource.macUrl:
        return _parseMacUrl(html, episodeId);
      case EncodedUrlSource.iframe:
        return _parseIframe(html);
    }
  }

  /// 解析 player_data JSON 中的加密串
  List<String> _parsePlayerData(String html) {
    final document = parse(html);
    final scripts = document.querySelectorAll("script");
    final target = scripts.where((s) => s.text.contains(playerDataKey));

    for (final script in target) {
      final start = script.text.indexOf('{');
      final end = script.text.lastIndexOf('}');
      if (start < 0 || end <= start) continue;
      try {
        final jsonStr =
            json.decode(script.text.substring(start, end + 1))
                as Map<String, dynamic>;
        final url = jsonStr['url']?.toString() ?? '';
        final encrypt = (jsonStr['encrypt'] as num?)?.toInt() ?? 0;
        if (url.isEmpty) continue;
        return [_decode(url, encrypt)];
      } catch (_) {
        continue;
      }
    }
    return [];
  }

  /// 解析 mac_url=unescape('%u7b2c1%u96c6%24...') 中的加密串
  /// 多集以 `#` 分隔，每集为 `集名$加密串`
  /// [episodeId] 用于定位当前集，定位失败时返回全部候选
  List<String> _parseMacUrl(String html, String episodeId) {
    final match = RegExp(
      r"mac_url\s*=\s*unescape\('([^']*)'\)",
    ).firstMatch(html);
    if (match == null) return [];

    final raw = _unescapeUnicode(match.group(1) ?? '');
    final entries = raw.split('#').where((e) => e.contains(r'$')).toList();

    final currentNum = _extractNum(episodeId);
    if (currentNum != null) {
      for (var i = 0; i < entries.length; i++) {
        final encoded = entries[i].split(r'$').last.trim();
        if (i + 1 == currentNum && encoded.isNotEmpty) {
          final rest = entries
              .where((e) => e != entries[i])
              .map((e) => e.split(r'$').last.trim())
              .where((e) => e.isNotEmpty)
              .toList();
          return [encoded, ...rest];
        }
      }
    }

    return entries
        .map((e) => e.split(r'$').last.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// 解析 iframe 的 ?url= 参数中的加密串
  List<String> _parseIframe(String html) {
    final document = parse(html);
    final iframes = document.querySelectorAll("iframe");
    for (final iframe in iframes) {
      final src = iframe.attributes['src'] ?? '';
      if (!src.contains('url=')) continue;
      final uri = Uri.tryParse(src);
      final encoded = uri?.queryParameters['url'];
      if (encoded != null && encoded.isNotEmpty) {
        return [encoded];
      }
    }
    final match = RegExp(r'url=([^"&\s]+)').firstMatch(html);
    if (match != null) {
      return [Uri.decodeComponent(match.group(1) ?? '')];
    }
    return [];
  }

  /// 从剧集地址中提取集数，如 `num-3.html` / `num-12.html`
  int? _extractNum(String episodeId) {
    final match = RegExp(r'num-(\d+)').firstMatch(episodeId);
    if (match != null) {
      return int.tryParse(match.group(1) ?? '');
    }
    final tail = RegExp(r'(\d+)\.html').firstMatch(episodeId);
    if (tail != null) {
      return int.tryParse(tail.group(1) ?? '');
    }
    return null;
  }

  /// 解码 %uXXXX 形式的 Unicode 转义
  String _unescapeUnicode(String input) {
    return input.replaceAllMapped(
      RegExp(r'%u([0-9a-fA-F]{4})'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );
  }

  /// 解码 player_data 中的 url
  /// [encrypt] 为 0 时原始串仍可能保留 URL 转义，需解码
  String _decode(String encodedUrl, int encrypt) {
    switch (encrypt) {
      case 0:
        return Uri.decodeComponent(encodedUrl);
      case 1:
        return Uri.decodeFull(encodedUrl);
      default:
        return encodedUrl;
    }
  }

  /// 请求云播放器页并提取内联的 Vurl
  Future<String?> _resolveM3u8(
    String encodedUrl,
    void Function(String) exceptionHandler,
  ) async {
    final playerUrl = '$playerHost?url=${Uri.encodeComponent(encodedUrl)}';
    final res = await HttpUtil.createDio(
      referer: getBaseUrl(),
    ).get<String>(playerUrl);

    final html = res.data;
    if (html == null || html.isEmpty) {
      return null;
    }

    final match = RegExp(r"Vurl\s*=\s*'([^']+)'").firstMatch(html);
    var vurl = match?.group(1) ?? '';
    if (vurl.isEmpty) return null;

    vurl = vurl.replaceAll(r'\', '');
    if (_isPlayable(vurl)) {
      return vurl;
    }
    LoggerUtil.logger.w('Vurl 为非标准播放源，已忽略: $vurl');
    return null;
  }

  /// 判断是否为可直接播放的地址
  bool _isPlayable(String url) {
    final lower = url.toLowerCase();
    if (lower.startsWith('http') &&
        (lower.contains('.m3u8') || lower.contains('.mp4'))) {
      return true;
    }
    return false;
  }
}
