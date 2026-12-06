import 'package:holo/entity/rule.dart';
import 'package:holo/service/impl/animation/maccms_cloud_player.dart';

/// 美果TV 动画源服务
/// MacCMS 站点，播放器使用 lfmpbr 云播放器
class MeiGuoTV extends MaccmsCloudPlayerSource {
  MeiGuoTV()
    : super(
        rule: Rule(
          name: "美果TV",
          baseUrl: "https://www.mgmgtv.tv",
          logoUrl: "https://xcdn.khfed.com:8443/mgtv/macplus/img/logo.png",
          useWebView: false,
          searchUrl: "/index.php/vod/search.html?wd={keyword}",
          fullSearchUrl: false,
          searchRequestMethod: RequestMethod.get,
          searchSelector: "li.bottom-line",
          itemIdSelector: "h3.title>a",
          itemTitleSelector: "h3.title>a",
          itemImgSelector: "a.v-thumb",
          itemImgFromSrc: false,
          itemGenreSelector: "p>span.text-muted",
          detailUrl: "{mediaId}",
          fullDetailUrl: false,
          detailRequestMethod: RequestMethod.get,
          lineSelector: "ul.macplus-content__playlist",
          episodeSelector: "li>a",
          episodeReverse: false,
        ),
      );

  @override
  String get playerHost => "https://m3u8.lfmpbr.com:8443";
}
