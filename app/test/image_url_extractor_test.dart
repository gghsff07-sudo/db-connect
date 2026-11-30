import 'package:flutter_test/flutter_test.dart';
import 'package:db_monitor/services/image_url_extractor.dart';

/// v2.8: the image-preview widget needs the FIRST Markdown image URL of a
/// message body. Relative URLs resolve against the cloud base exactly like
/// the in-app renderer; video/bare links must NOT match; data: URLs pass
/// through (the Flutter side decodes them to a file for RemoteViews).
void main() {
  group('extractFirstImageUrl', () {
    test('finds the first image link', () {
      const body = '# Title\n\n![first](https://x.test/a.png) and '
          '![second](https://x.test/b.png)';
      expect(extractFirstImageUrl(body), 'https://x.test/a.png');
    });

    test('ignores bare video and labelled video links', () {
      const body = '[](/v/clip.mp4) and [video](https://x.test/v.mp4) '
          'and [a link](https://x.test/page)';
      expect(extractFirstImageUrl(body), isNull);
    });

    test('does not match link syntax without the image bang', () {
      const body = '[not an image](https://x.test/a.png)';
      expect(extractFirstImageUrl(body), isNull);
    });

    test('resolves relative urls against the cloud base', () {
      const body = '![chart](/img/chart.png)';
      expect(
        extractFirstImageUrl(body, baseUrl: 'https://proj.test/api/items'),
        'https://proj.test/img/chart.png',
      );
    });

    test('returns null for relative urls with no base', () {
      const body = '![chart](/img/chart.png)';
      expect(extractFirstImageUrl(body), isNull);
    });

    test('handles a title suffix in the markdown image', () {
      const body = '![alt](https://x.test/a.png "the title")';
      expect(extractFirstImageUrl(body), 'https://x.test/a.png');
    });

    test('empty body gives null', () {
      expect(extractFirstImageUrl(''), isNull);
    });

    test('url with parentheses-free query string is kept whole', () {
      const body = '![i](https://x.test/a.png?w=512&h=512)';
      expect(extractFirstImageUrl(body), 'https://x.test/a.png?w=512&h=512');
    });
  });

  group('resolveImageUrl', () {
    test('data url passes through', () {
      expect(
        resolveImageUrl('data:image/png;base64,AAAA',
            baseUrl: 'https://x.test'),
        'data:image/png;base64,AAAA',
      );
    });

    test('protocol-relative url resolves against the base', () {
      expect(
        resolveImageUrl('//cdn.test/i.png', baseUrl: 'https://x.test/api'),
        'https://cdn.test/i.png',
      );
    });

    test('garbage base url yields null, not a crash', () {
      expect(resolveImageUrl('/i.png', baseUrl: 'http://[bad'), isNull);
    });
  });
}
