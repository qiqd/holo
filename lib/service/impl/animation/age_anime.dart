import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:holo/entity/rule.dart';
import 'package:holo/service/common_source_service.dart';
import 'package:holo/util/http_util.dart';
import 'package:holo/util/logger_util.dart';

/// AGE动漫（www.agedm.io）
///
/// 该站点为自建 CMS（非 MacCMS），播放链路：
/// 1. 播放页 `/play/{id}/{sid}/{nid}` 内静态存在 `iframe#iframeForVideo`，
///    其 src 指向第三方解析壳 `https://m3u8.wuzhoupai.com:8443/?url=age_<加密串>`
/// 2. 请求壳页可直接得到内联明文地址 `var Vurl = 'https://.../index.m3u8'`
/// 3. 壳页无 CORS 头且与主站跨域，规则 JS 在播放页上下文无法读取，故播放解析由 Dart 实现；
///    搜索与详情仍沿用规则中的 CSS 配置
///
/// 注意：壳页域名证书链不完整，需关闭证书校验；m3u8 地址含中文需 encodeURI。
class AgeAnime extends CommonSourceService {
  AgeAnime()
    : super(
        rule: Rule(
          name: "AGE动漫",
          baseUrl: "https://www.agedm.io",
          logoUrl: "https://www.agedm.io/favicon.ico",
          useWebView: false,
          searchUrl: "/search?query={keyword}",
          fullSearchUrl: false,
          searchRequestMethod: RequestMethod.get,
          timeout: 20,
          searchSelector: "div.card.cata_video_item",
          itemImgSelector: "img.video_thumbs",
          itemImgFromSrc: false,
          itemTitleSelector: "h5.card-title a",
          itemIdSelector: "h5.card-title a",
          itemGenreSelector: "span.video_play_status",
          detailUrl: "{mediaId}",
          fullDetailUrl: false,
          detailRequestMethod: RequestMethod.get,
          lineSelector: "ul.video_detail_episode",
          episodeSelector: "a",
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
      final page = await HttpUtil.createDio(
        referer: getBaseUrl(),
      ).get<String>(playPageUrl);

      final html = page.data;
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

      final videoUrl = _extractVurl(shellHtml);
      if (videoUrl == null || videoUrl.isEmpty) {
        exceptionHandler('未从壳页解析到播放地址');
        return null;
      }
      return videoUrl;
    } catch (e) {
      LoggerUtil.logger.e('AgeAnime fetchVideoUrl error: $e');
      exceptionHandler(e.toString());
      return null;
    }
  }

  /// 从播放页 HTML 中提取播放器壳页地址
  /// 播放页形如 `<iframe id="iframeForVideo" src="https://m3u8.wuzhoupai.com:8443/?url=age_...">`
  String? _extractShellUrl(String html) {
    final iframeMatch = RegExp(
      r'<iframe[^>]*id="iframeForVideo"[^>]*src="([^"]+)"',
    ).firstMatch(html);
    var src = iframeMatch?.group(1) ?? '';
    if (src.isEmpty) {
      final fallback = RegExp(r'<iframe[^>]*src="([^"]+)"').firstMatch(html);
      src = fallback?.group(1) ?? '';
    }
    if (src.isEmpty) return null;
    src = src.replaceAll('&amp;', '&');
    if (src.startsWith('//')) {
      src = 'https:$src';
    } else if (!src.startsWith('http')) {
      src = getBaseUrl() + src;
    }
    return src;
  }

  /// 请求壳页 HTML
  /// 壳页域名证书链不完整，需关闭证书校验
  Future<String?> _fetchShellHtml(String shellUrl) async {
    final dio = HttpUtil.createDio(referer: getBaseUrl());
    final adapter = dio.httpClientAdapter;
    if (adapter is IOHttpClientAdapter) {
      adapter.createHttpClient = () {
        final client = HttpClient()
          ..badCertificateCallback = (cert, host, port) => true;
        return client;
      };
    }
    final res = await dio.get<String>(
      shellUrl,
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    return res.data;
  }

  /// 从壳页 HTML 中匹配 `var Vurl = '<m3u8 地址>'`
  String? _extractVurl(String html) {
    final match = RegExp(r"Vurl\s*=\s*'([^']+)'").firstMatch(html);
    var url = match?.group(1) ?? '';
    if (url.isEmpty) {
      final fallback = RegExp(r'Vurl\s*=\s*"([^"]+)"').firstMatch(html);
      url = fallback?.group(1) ?? '';
    }
    if (url.isEmpty) return null;
    url = url.replaceAll(r'\/', '/');
    return _encodeUrl(url);
  }

  /// 对地址中的中文等非 ASCII 字符做编码，避免请求 404
  String _encodeUrl(String url) {
    try {
      final uri = Uri.parse(url);
      final encodedPath = uri.pathSegments.map(Uri.encodeComponent).join('/');
      return uri.replace(path: '/$encodedPath').toString();
    } catch (_) {
      return url;
    }
  }
}
