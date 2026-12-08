import 'dart:convert';

import 'package:holo/entity/rule.dart';
import 'package:holo/service/common_source_service.dart';
import 'package:holo/util/http_util.dart';
import 'package:holo/util/logger_util.dart';
import 'package:html/parser.dart';

/// MiFun 动漫（ios.mifun.org）
///
/// 该站点播放链路（标准 MacCMS + data.m3u8.in 加密播放器）：
/// 1. 播放页为 MacCMS 结构，内联 `player_aaaa={"url":"video__<加密串>","from":"<线路>"}`，
///    `div#playleft iframe` 的 src 由脚本运行时拼接（`$('#playerMainFrame').attr('src','https://data.m3u8.in/player/?url=')`），
///    静态 HTML 中并不存在完整地址，故由 `player_aaaa.url` 与播放器域名组合出壳页地址
/// 2. 壳页内联 `const Url = "video__<加密串>"` 与 `const Sign = "<签名>"`
///    （sign 由壳页服务端下发且与 url 一一对应，无法自行计算）
/// 3. 请求 `<壳页目录>/api.php?url=<Url>&sign=<Sign>` 得到
///    `{"code":200,"url":"<真实 m3u8 地址>"}`
///
/// 说明：播放页与壳页跨域，规则 JS 在播放页上下文无法读取壳页内的 sign，
/// 因此播放页解析必须由 Dart 实现；搜索与详情仍沿用规则中的 CSS 配置。
class Mifun extends CommonSourceService {
  Mifun()
    : super(
        rule: Rule(
          name: "MiFun动漫",
          baseUrl: "https://ios.mifun.org",
          logoUrl: "https://ios.mifun.org/favicon.ico",
          useWebView: true,
          searchUrl: "/vodsearch/?wd={keyword}",
          fullSearchUrl: false,
          searchRequestMethod: RequestMethod.get,
          timeout: 20,
          searchSelector: "ul.hl-one-list li.hl-list-item",
          itemImgSelector: "a.hl-item-thumb",
          itemImgFromSrc: false,
          itemTitleSelector: ".hl-item-title a",
          itemIdSelector: ".hl-item-title a",
          itemGenreSelector: "div.hl-pic-tag",
          detailUrl: "{mediaId}",
          fullDetailUrl: false,
          detailRequestMethod: RequestMethod.get,
          lineSelector: "ul.hl-plays-list",
          episodeSelector: "li>a",
          episodeReverse: false,
          playerUrl: "{episodeId}",
          fullPlayerUrl: false,
          embedVideoSelector: "",
        ),
      );

  @override
  Future<String?> fetchVideoUrl(
    String episodeId,
    void Function(String) exceptionHandler,
  ) async {
    try {
      final playPageUrl = episodeId.contains('http')
          ? episodeId
          : getBaseUrl() + episodeId;
      final res = await HttpUtil.createDio(
        referer: getBaseUrl(),
      ).get<String>(playPageUrl);

      final html = res.data;
      if (html == null || html.isEmpty) {
        exceptionHandler('播放页内容为空');
        return null;
      }

      final shellUrl = _extractShellUrl(html);
      if (shellUrl == null || shellUrl.isEmpty) {
        exceptionHandler('未找到播放器壳页地址');
        return null;
      }

      final shellHtml = await _fetchShellHtml(shellUrl);
      if (shellHtml == null || shellHtml.isEmpty) {
        exceptionHandler('壳页内容为空');
        return null;
      }

      final url = _matchConst(shellHtml, 'Url');
      final sign = _matchConst(shellHtml, 'Sign');
      if (url == null || url.isEmpty || sign == null || sign.isEmpty) {
        exceptionHandler('未从壳页解析到 Url/Sign');
        return null;
      }

      final apiUrl = _buildApiUrl(shellUrl, url, sign);
      final apiRes = await HttpUtil.createDio(
        referer: shellUrl,
      ).get<String>(apiUrl);

      final body = apiRes.data;
      if (body == null || body.isEmpty) {
        exceptionHandler('解析接口返回为空');
        return null;
      }

      final m3u8 = _parseApiResult(body);
      if (m3u8 == null || m3u8.isEmpty) {
        exceptionHandler('解析接口未返回有效播放地址: $body');
        return null;
      }
      return m3u8;
    } catch (e) {
      LoggerUtil.logger.e('Mifun fetchVideoUrl error: $e');
      exceptionHandler(e.toString());
      return null;
    }
  }

  /// 从播放页 HTML 中提取壳页地址
  ///
  /// 播放页为标准 MacCMS，内联 `player_aaaa={"url":"video__<加密串>","from":"<线路>"}`，
  /// iframe 的 src 由脚本在运行时拼接（`$('#playerMainFrame').attr('src','<域名>...')`），
  /// 静态 HTML 中并不存在完整地址。因此优先解析 `player_aaaa`，
  /// 再结合 HTML 中出现的播放器域名拼出壳页地址；兜底直接匹配 iframe 与全文正则。
  String? _extractShellUrl(String html) {
    final playerConfig = _parsePlayerAaaa(html);
    final encoded = playerConfig?['url'] ?? '';
    if (encoded.isNotEmpty) {
      final host = _extractPlayerHost(html);
      if (host.isNotEmpty) {
        return '$host/player/?url=$encoded';
      }
    }

    final document = parse(html);
    for (final iframe in document.querySelectorAll("iframe")) {
      var src = iframe.attributes['src'] ?? '';
      if (src.isEmpty) continue;
      if (src.startsWith('//')) {
        src = 'https:$src';
      } else if (!src.startsWith('http')) {
        src = getBaseUrl() + src;
      }
      if (src.contains('/player/')) {
        return src;
      }
    }

    final match = RegExp(
      r'https?:\/\/[^\s"<>]*\/player\/?\?url=video__[0-9A-Fa-f]+',
    ).firstMatch(html);
    if (match != null) {
      return match.group(0)!;
    }
    return null;
  }

  /// 解析 `player_aaaa={...}` 配置，返回其中的字段 Map
  Map<String, dynamic>? _parsePlayerAaaa(String html) {
    final match = RegExp(r'player_aaaa\s*=\s*(\{)').firstMatch(html);
    if (match == null) return null;
    final start = match.start + match.group(0)!.lastIndexOf('{');
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < html.length; i++) {
      final ch = html[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          final raw = html.substring(start, i + 1);
          try {
            return json.decode(raw) as Map<String, dynamic>;
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }

  /// 从播放页 HTML 中提取播放器域名
  /// 形如 `$('#playerMainFrame').attr('src','https://data.m3u8.in/player/?url='`
  String _extractPlayerHost(String html) {
    final match = RegExp(
      r'(?:https?:)?//([^\s\x22\x27<>]+)/player/?\?url=',
    ).firstMatch(html);
    if (match != null) {
      final authority = match.group(1)!;
      var scheme = 'https';
      final schemeMatch = RegExp(
        r'(https?):\/\/' + RegExp.escape(authority),
      ).firstMatch(html);
      if (schemeMatch != null) {
        scheme = schemeMatch.group(1)!;
      }
      return '$scheme://$authority';
    }
    return '';
  }

  /// 请求壳页 HTML
  Future<String?> _fetchShellHtml(String shellUrl) async {
    final res = await HttpUtil.createDio(
      referer: shellUrl,
    ).get<String>(shellUrl);
    return res.data;
  }

  /// 从壳页 HTML 中匹配 `const <name> = "<value>"` 或 `var <name> = "<value>"`
  String? _matchConst(String html, String name) {
    final match = RegExp(
      r'(?:const|var|let)\s+' + name + r'\s*=\s*"([^"]*)"',
    ).firstMatch(html);
    return match?.group(1);
  }

  /// 基于壳页地址推导解析接口地址
  /// 壳页形如 `https://data.m3u8.in/player/?url=...`，
  /// 解析接口为同目录的 `https://data.m3u8.in/player/api.php`
  String _buildApiUrl(String shellUrl, String url, String sign) {
    final uri = Uri.parse(shellUrl);
    final dir = uri.path.endsWith('/')
        ? uri.path
        : uri.path.substring(0, uri.path.lastIndexOf('/') + 1);
    final api = Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: '${dir}api.php',
      queryParameters: {'url': url, 'sign': sign},
    );
    return api.toString();
  }

  /// 解析接口 JSON 结果，提取真实 m3u8/mp4 地址
  String? _parseApiResult(String body) {
    try {
      final map = json.decode(body) as Map<String, dynamic>;
      final code = map['code'];
      final url = map['url']?.toString() ?? '';
      if (url.isEmpty) return null;
      if (code != null && code.toString() != '200') return null;
      return url;
    } catch (_) {
      final match = RegExp(
        r'https?:[^"\s]*\.(?:m3u8|mp4)[^"\s]*',
      ).firstMatch(body);
      return match?.group(0)?.replaceAll(r'\/', '/');
    }
  }
}
