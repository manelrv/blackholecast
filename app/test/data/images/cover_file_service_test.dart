import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

class _Response implements FileServiceResponse {
  _Response(this.validTill);

  @override
  final DateTime validTill;

  @override
  Stream<List<int>> get content => Stream.value([1, 2, 3]);

  @override
  int? get contentLength => 3;

  @override
  int get statusCode => 200;

  @override
  String? get eTag => '"abc"';

  @override
  String get fileExtension => '.jpg';
}

class _Inner extends FileService {
  _Inner(this.validFor);

  final Duration validFor;
  final requested = <String>[];

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    requested.add(url);
    return _Response(DateTime.now().add(validFor));
  }
}

void main() {
  test('every cover download stays valid at least 30 days', () async {
    // A CDN with max-age=3600: without the floor the cover (or its
    // thumbnail, which inherits the original's validity) downloads hourly.
    final inner = _Inner(const Duration(hours: 1));
    final response = await CoverFileService(inner).get('https://cdn/a.jpg');
    expect(inner.requested, ['https://cdn/a.jpg']);
    expect(
      response.validTill.isAfter(
        DateTime.now().add(coverMinValidity - const Duration(minutes: 1)),
      ),
      isTrue,
    );
    // Everything else is passed through.
    expect(response.statusCode, 200);
    expect(response.eTag, '"abc"');
    expect(response.fileExtension, '.jpg');
    expect(response.contentLength, 3);
    expect(await response.content.first, [1, 2, 3]);
  });

  test('a longer HTTP validity is kept', () async {
    final response = await CoverFileService(_Inner(const Duration(days: 90)))
        .get('https://cdn/a.jpg');
    expect(
      response.validTill.isAfter(DateTime.now().add(const Duration(days: 89))),
      isTrue,
    );
  });
}
