import 'package:holo/entity/rule.dart';
import 'package:holo/service/common_source_service.dart';
import 'package:holo/util/http_util.dart';
import 'package:holo/util/logger_util.dart';
import 'package:html/parser.dart';

/// 无名影视网（yinghuadm.cn）
///
/// 该站点播放链路：
/// 1. 搜索 `/vod/search.html?wd=<关键词>`，结果项为 `div.result_list`
/// 2. 详情 `/vod/detail/id/<拼音>.html`，线路为 `ul.con_c2_list`
/// 3. 集地址 `/vod/play/id/<拼音>/sid/<线路>/nid/<集>.html`
/// 4. 播放页内嵌 `https://vip.ffzy-plays.com/share/<id>` iframe
/// 5. 该播放器页内联 `const url = "<相对路径>"`，补全播放器域名即为 m3u8 地址
class WuMingYingShi extends CommonSourceService {
  static const String _playerBaseUrl = "https://vip.ffzy-plays.com";

  WuMingYingShi()
    : super(
        rule: Rule(
          name: "无名影视",
          baseUrl: "https://yinghuadm.cn",
          logoUrl: "https://yinghuadm.cn/favicon.ico",
          useWebView: false,
          searchUrl: "/vod/search.html?wd={keyword}",
          fullSearchUrl: false,
          searchRequestMethod: RequestMethod.get,
          searchSelector: "div.result_list",
          itemIdSelector: "a.pic",
          itemTitleSelector: "div.result_title>a",
          itemImgSelector: "div.img_wrapper",
          itemImgFromSrc: false,
          detailUrl: "{mediaId}",
          fullDetailUrl: false,
          detailRequestMethod: RequestMethod.get,
          lineSelector: "ul.con_c2_list",
          episodeSelector: "li>a",
          episodeReverse: false,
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

      final candidates = _extractCandidates(html);
      if (candidates.isEmpty) {
        exceptionHandler('未找到播放器地址');
        return null;
      }

      final errors = <String>[];
      for (final candidate in candidates) {
        final lower = candidate.toLowerCase();
        if (lower.startsWith('http') &&
            (lower.contains('.m3u8') || lower.contains('.mp4'))) {
          return candidate;
        }
        final videoUrl = await _resolveM3u8(candidate, errors.add);
        if (videoUrl != null && videoUrl.isNotEmpty) {
          return videoUrl;
        }
      }
      exceptionHandler(
        errors.isEmpty ? '未获取到有效的 m3u8 播放地址' : errors.join('; '),
      );
      return null;
    } catch (e) {
      LoggerUtil.logger.e('WuMingYingShi fetchVideoUrl error: $e');
      exceptionHandler(e.toString());
      return null;
    }
  }

  /// 提取播放页所有候选播放地址：优先 `"url"` 字段，其次 iframe，最后全文匹配
  List<String> _extractCandidates(String html) {
    final result = <String>[];
    void add(String url) {
      final normalized = url.replaceAll(r'\/', '/').trim();
      if (normalized.isEmpty) return;
      if (!normalized.contains('http')) return;
      if (result.contains(normalized)) return;
      result.add(normalized);
    }

    final urlPattern = RegExp(r'"url"\s*:\s*"([^"]+)"');
    for (final match in urlPattern.allMatches(html)) {
      add(match.group(1)!);
    }
    final document = parse(html);
    for (final iframe in document.querySelectorAll("iframe")) {
      add(iframe.attributes['src'] ?? '');
    }
    for (final match in RegExp(
      r"(https?://[^\s\u0022\u0027<>]*\.(?:m3u8|mp4)[^\s\u0022\u0027<>]*)",
    ).allMatches(html)) {
      add(match.group(1)!);
    }
    return result.where((u) {
      final lower = u.toLowerCase();
      return lower.contains('.m3u8') ||
          lower.contains('.mp4') ||
          lower.contains('/share/');
    }).toList();
  }

  /// 请求 ffzy 播放器页并提取内联 `const url = "<相对路径>"`
  Future<String?> _resolveM3u8(
    String shareUrl,
    void Function(String) exceptionHandler,
  ) async {
    final res = await HttpUtil.createDio(
      referer: shareUrl,
    ).get<String>(shareUrl);

    final html = res.data;
    if (html == null || html.isEmpty) {
      return null;
    }

    final match = RegExp(r'const\s+url\s*=\s*"([^"]+)"').firstMatch(html);
    var vurl = match?.group(1) ?? '';
    if (vurl.isEmpty) return null;

    vurl = vurl.replaceAll(RegExp(r'\\'), '');
    if (!vurl.startsWith('http')) {
      final uri = Uri.tryParse(shareUrl);
      final origin = uri != null
          ? '${uri.scheme}://${uri.host}'
          : _playerBaseUrl;
      vurl = vurl.startsWith('/') ? '$origin$vurl' : '$origin/$vurl';
    }

    final lower = vurl.toLowerCase();
    if (lower.contains('.m3u8') || lower.contains('.mp4')) {
      return vurl;
    }
    LoggerUtil.logger.w('非标准播放源，已忽略: $vurl');
    return null;
  }
}
