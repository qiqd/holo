import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:holo/entity/media.dart';
import 'package:holo/entity/rule.dart';
import 'package:holo/service/impl/animation/maccms_cloud_player.dart';
import 'package:holo/util/http_util.dart';
import 'package:holo/util/logger_util.dart';
import 'package:html/parser.dart';

/// 88影视网 动画源服务
/// MacCMS 站点，播放页内联 iframe 指向 lfmpbr 云播放器
class Yi88Tv extends MaccmsCloudPlayerSource {
  Yi88Tv()
    : super(
        rule: Rule(
          name: "88影视网",
          baseUrl: "https://www.88ystv.cc",
          logoUrl: "https://www.88ystv.cc/favicon.ico",
          useWebView: false,
          searchUrl: "/search/",
          fullSearchUrl: false,
          searchRequestMethod: RequestMethod.post,
          searchSelector: "li.p1",
          itemIdSelector: "a[title]",
          itemTitleSelector: "p.name",
          itemImgSelector: "img",
          itemImgFromSrc: true,
          itemGenreSelector: "p.actor",
          detailUrl: "{mediaId}",
          fullDetailUrl: false,
          detailRequestMethod: RequestMethod.get,
          lineSelector: "div.videourl",
          episodeSelector: "li>a",
          episodeReverse: false,
        ),
      );

  @override
  String get playerHost => "https://m3u8.lfmpbr.com:8443";

  @override
  EncodedUrlSource get encodedUrlSource => EncodedUrlSource.iframe;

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
      final dio = HttpUtil.createDio(referer: getBaseUrl());
      final res = await dio.post<String>(
        '${getBaseUrl()}/search/',
        data: {'wd': keyword},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 400,
        ),
      );

      var html = res.data ?? '';
      if (res.statusCode == 302) {
        final rawLocation = res.headers.value('location') ?? '';
        if (rawLocation.isNotEmpty) {
          final location = _fixLocationEncoding(rawLocation);
          final redirectUrl = location.startsWith('http')
              ? location
              : getBaseUrl() + location;
          html = await dio.get<String>(redirectUrl).then((r) => r.data ?? '');
        }
      }
      if (html.isEmpty) return [];

      final doc = parse(html);
      final items = doc.querySelectorAll("li.p1");

      return items
          .map((e) {
            final anchor = e.querySelector("a[title]");
            final id = anchor?.attributes['href'] ?? '';
            final title =
                e.querySelector("p.name")?.text.trim() ??
                anchor?.attributes['title'] ??
                '';
            if (id.isEmpty || title.isEmpty) return null;

            var imgUrl =
                e.querySelector("img")?.attributes['data-original'] ??
                e.querySelector("img")?.attributes['src'] ??
                '';
            imgUrl = imgUrl.contains('http') ? imgUrl : getBaseUrl() + imgUrl;

            final genre = e.querySelector("p.actor")?.text.trim() ?? '';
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
      LoggerUtil.logger.e('Yi88Tv fetchSearch error: $e');
      exceptionHandler(e.toString());
      return [];
    }
  }

  /// 修复 302 跳转 location 的字符编码错乱
  /// 服务器返回的 location 为原始 UTF-8 字节，被 Dio 按 latin1 解析
  /// 需重新按 latin1 编码回字节后再按 UTF-8 解码还原中文
  String _fixLocationEncoding(String input) {
    try {
      return utf8.decode(latin1.encode(input));
    } catch (_) {
      return input;
    }
  }
}
