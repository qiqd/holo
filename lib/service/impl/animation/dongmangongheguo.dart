import 'package:holo/entity/rule.dart';
import 'package:holo/service/common_source_service.dart';
import 'package:holo/util/http_util.dart';
import 'package:holo/util/logger_util.dart';

/// 动漫共和国（原 OmoFun）
///
/// 该站点播放链路：
/// 1. 详情页 `/m/<id>.html` 中每条线路为 `ul.stui-content__playlist`
/// 2. 集地址 `/h/<id>-<线路>-<集数>.html`，播放页内联 `var now="<播放页地址>"`
/// 3. 播放页地址内联 `const vid = '<m3u8 地址>'`
class DongManGongHeGuo extends CommonSourceService {
  DongManGongHeGuo()
    : super(
        rule: Rule(
          name: "动漫共和国",
          baseUrl: "https://www.dmghg123.com",
          logoUrl: "https://www.dmghg123.com/favicon.ico",
          useWebView: false,
          searchUrl: "/search.php?searchword={keyword}",
          fullSearchUrl: false,
          searchRequestMethod: RequestMethod.get,
          searchSelector: "li.stui-vodlist__item",
          itemIdSelector: "h4.stui-vodlist__title>a",
          itemTitleSelector: "h4.stui-vodlist__title>a",
          itemImgSelector: "a.stui-vodlist__thumb",
          itemImgFromSrc: false,
          detailUrl: "{mediaId}",
          fullDetailUrl: false,
          detailRequestMethod: RequestMethod.get,
          lineSelector: "ul.stui-content__playlist",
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
      final viewUrl = episodeId.contains('http')
          ? episodeId
          : getBaseUrl() + episodeId;
      final res = await HttpUtil.createDio(
        referer: getBaseUrl(),
      ).get<String>(viewUrl);

      final html = res.data;
      if (html == null || html.isEmpty) {
        exceptionHandler('播放页内容为空');
        return null;
      }

      final now = RegExp(
        r'var\s+now\s*=\s*"([^"]+)"',
      ).firstMatch(html)?.group(1);

      if (now == null || now.isEmpty) {
        exceptionHandler('未找到播放地址');
        return null;
      }

      final lowerNow = now.toLowerCase();
      if (lowerNow.startsWith('http') &&
          (lowerNow.contains('.m3u8') || lowerNow.contains('.mp4'))) {
        return now;
      }

      final videoUrl = await _resolveM3u8(now, exceptionHandler);
      if (videoUrl == null || videoUrl.isEmpty) {
        exceptionHandler('未获取到有效的 m3u8 播放地址');
        return null;
      }
      return videoUrl;
    } catch (e) {
      LoggerUtil.logger.e('DongManGongHeGuo fetchVideoUrl error: $e');
      exceptionHandler(e.toString());
      return null;
    }
  }

  /// 请求播放地址页并提取内联的 `const vid = '<m3u8>'`
  Future<String?> _resolveM3u8(
    String playPageUrl,
    void Function(String) exceptionHandler,
  ) async {
    final res = await HttpUtil.createDio(
      referer: getBaseUrl(),
    ).get<String>(playPageUrl);

    final html = res.data;
    if (html == null || html.isEmpty) {
      return null;
    }

    final match = RegExp(r"const\s+vid\s*=\s*'([^']+)'").firstMatch(html);
    var vurl = match?.group(1) ?? '';
    if (vurl.isEmpty) return null;

    vurl = vurl.replaceAll(RegExp(r'\\'), '');
    final lower = vurl.toLowerCase();
    if (lower.startsWith('http') &&
        (lower.contains('.m3u8') || lower.contains('.mp4'))) {
      return vurl;
    }
    LoggerUtil.logger.w('非标准播放源，已忽略: $vurl');
    return null;
  }
}
