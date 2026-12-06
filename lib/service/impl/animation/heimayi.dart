import 'package:holo/entity/media.dart';
import 'package:holo/entity/rule.dart';
import 'package:holo/service/impl/animation/maccms_cloud_player.dart';
import 'package:holo/util/http_util.dart';
import 'package:holo/util/logger_util.dart';
import 'package:html/parser.dart';

/// 黑蚂蚁影院 动画源服务
/// MacCMS 站点，播放器使用 lfmpbr 云播放器
/// 搜索页会混入"相关推荐"结果，需按关键词过滤
class HeiMaYi extends MaccmsCloudPlayerSource {
  HeiMaYi()
    : super(
        rule: Rule(
          name: "黑蚂蚁影院",
          baseUrl: "https://www.91mayitv.com",
          logoUrl: "https://www.91mayitv.com/favicon.ico",
          useWebView: false,
          searchUrl: "/vodsearch/-------------/?wd={keyword}",
          fullSearchUrl: false,
          searchRequestMethod: RequestMethod.get,
          searchSelector: "ul.stui-vodlist__media li",
          itemIdSelector: "h3.title>a",
          itemTitleSelector: "h3.title>a",
          itemImgSelector: "a.v-thumb",
          itemImgFromSrc: false,
          itemGenreSelector: "p",
          detailUrl: "{mediaId}",
          fullDetailUrl: false,
          detailRequestMethod: RequestMethod.get,
          lineSelector: "ul.stui-content__playlist",
          episodeSelector: "li>a",
          episodeReverse: false,
        ),
      );

  @override
  String get playerHost => "https://m3u8.lfmpbr.com:8443";

  /// 覆写搜索：过滤掉非关键词命中的"相关推荐"条目
  @override
  Future<List<Media>> fetchSearch(
    String keyword,
    int page,
    int size,
    void Function(String) exceptionHandler, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    try {
      final searchUrl =
          '${getBaseUrl()}'
          '/vodsearch/-------------/?wd=${Uri.encodeComponent(keyword)}';
      final res = await HttpUtil.createDio().get<String>(searchUrl);
      final html = res.data;
      if (html == null || html.isEmpty) return [];

      final doc = parse(html);
      final items = doc.querySelectorAll("ul.stui-vodlist__media li");

      return items
          .map((e) {
            final id = e.querySelector("h3.title>a")?.attributes['href'] ?? '';
            final title = e.querySelector("h3.title>a")?.text ?? '';
            if (id.isEmpty || title.isEmpty) return null;
            if (!title.contains(keyword)) return null;

            var imgUrl =
                e.querySelector("a.v-thumb")?.attributes['data-original'] ?? '';
            imgUrl = imgUrl.isEmpty
                ? (e.querySelector("a.v-thumb")?.attributes['src'] ?? '')
                : imgUrl;
            imgUrl = imgUrl.contains('http') ? imgUrl : getBaseUrl() + imgUrl;

            final genre = e.querySelector("p")?.text.trim() ?? '';
            return Media(
              id: id,
              title: title.trim(),
              coverUrl: imgUrl,
              type: genre.isEmpty ? null : genre,
            );
          })
          .whereType<Media>()
          .toList();
    } catch (e) {
      LoggerUtil.logger.e('HeiMaYi fetchSearch error: $e');
      exceptionHandler(e.toString());
      return [];
    }
  }
}
