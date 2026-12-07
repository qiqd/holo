import 'package:holo/entity/rule.dart';
import 'package:holo/service/impl/animation/maccms_cloud_player.dart';

/// 黑蚂蚁影院 动画源服务
/// MacCMS 站点，播放器使用 lfmpbr 云播放器
/// 搜索页会混入"相关推荐"结果，需按关键词过滤，过滤逻辑由 searchScript 在页面内完成
class HeiMaYi extends MaccmsCloudPlayerSource {
  HeiMaYi()
    : super(
        rule: Rule(
          name: "黑蚂蚁影院",
          baseUrl: "https://www.91mayitv.com",
          logoUrl: "https://www.91mayitv.com/favicon.ico",
          useWebView: true,
          useJsScript: true,
          isPureJs: false,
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
          searchScript: _searchScript,
        ),
      );

  @override
  String get playerHost => "https://m3u8.lfmpbr.com:8443";

  /// 搜索脚本：读取当前搜索页 DOM，过滤掉不含关键词的"相关推荐"条目
  static final String _searchScript = Rule.encodeScript('''
(function () {
  var base = location.origin;
  var keyword = "{keyword}";
  var items = document.querySelectorAll("ul.stui-vodlist__media li");
  var list = [];
  for (var i = 0; i < items.length; i++) {
    var e = items[i];
    var a = e.querySelector("h3.title>a");
    var href = a ? a.getAttribute("href") || "" : "";
    var title = a ? (a.textContent || "").trim() : "";
    if (!href || !title) continue;
    if (keyword && title.indexOf(keyword) < 0) continue;
    var thumb = e.querySelector("a.v-thumb");
    var img = thumb ? (thumb.getAttribute("data-original") || thumb.getAttribute("src") || "") : "";
    if (img && img.indexOf("http") !== 0) img = base + img;
    var p = e.querySelector("p");
    var genre = p ? (p.textContent || "").trim() : "";
    list.push({ id: href, title: title, coverUrl: img, type: genre || null });
  }
  return JSON.stringify(list);
})();
''');
}
