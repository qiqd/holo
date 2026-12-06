import 'package:dio/dio.dart';
import 'package:holo/entity/media.dart';
import 'package:holo/entity/rule.dart';
import 'package:holo/service/impl/animation/maccms_cloud_player.dart';
import 'package:holo/util/http_util.dart';
import 'package:holo/util/logger_util.dart';
import 'package:html/parser.dart';

/// 微博兔影视 动画源服务
/// MacCMS 站点，播放页内联 mac_url 加密串指向 lfmpbr 云播放器
class WeiBoTu extends MaccmsCloudPlayerSource {
  WeiBoTu()
    : super(
        rule: Rule(
          name: "微博兔影视",
          baseUrl: "https://www.wbtdy.cc",
          logoUrl: "https://www.wbtdy.cc/favicon.ico",
          useWebView: false,
          searchUrl: "/index.php?m=vod-search",
          fullSearchUrl: false,
          searchRequestMethod: RequestMethod.post,
          searchSelector: "div.movie-item",
          itemIdSelector: "a.movie-name",
          itemTitleSelector: "a.movie-name",
          itemImgSelector: "img",
          itemImgFromSrc: true,
          itemGenreSelector: "div.otherinfo",
          detailUrl: "{mediaId}",
          fullDetailUrl: false,
          detailRequestMethod: RequestMethod.get,
          lineSelector: "div.col-md-4",
          episodeSelector: "li>a",
          episodeReverse: false,
        ),
      );

  @override
  String get playerHost => "https://m3u8.lfmpbr.com:8443";

  @override
  EncodedUrlSource get encodedUrlSource => EncodedUrlSource.macUrl;

  /// 覆写搜索：站点搜索为 POST 表单提交，需手动提交 wd 字段
  @override
  Future<List<Media>> fetchSearch(
    String keyword,
    int page,
    int size,
    void Function(String) exceptionHandler, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    try {
      final res = await HttpUtil.createDio().post<String>(
        '${getBaseUrl()}/index.php?m=vod-search',
        data: {'wd': keyword},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          followRedirects: true,
        ),
      );
      final html = res.data;
      if (html == null || html.isEmpty) return [];

      final doc = parse(html);
      final items = doc.querySelectorAll("div.movie-item");

      return items
          .map((e) {
            final anchor = e.querySelector("a.movie-name");
            final id = anchor?.attributes['href'] ?? '';
            final title = anchor?.text.trim() ?? '';
            if (id.isEmpty || title.isEmpty) return null;
            if (!title.contains(keyword)) return null;

            var imgUrl = e.querySelector("img")?.attributes['src'] ?? '';
            imgUrl = imgUrl.contains('http') ? imgUrl : getBaseUrl() + imgUrl;

            final genre = e.querySelector("div.otherinfo")?.text.trim() ?? '';
            return Media(
              id: id,
              title: title,
              coverUrl: imgUrl,
              type: genre.isEmpty ? null : genre,
            );
          })
          .whereType<Media>()
          .toList();
    } catch (e) {
      LoggerUtil.logger.e('WeiBoTu fetchSearch error: $e');
      exceptionHandler(e.toString());
      return [];
    }
  }
}
