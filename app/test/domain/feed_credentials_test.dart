import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('credentialsFromUserInfo', () {
    test('null without userinfo', () {
      expect(
        credentialsFromUserInfo(Uri.parse('https://a.example.com/f')),
        isNull,
      );
    });

    test('splits user and password and decodes percent escapes', () {
      final c = credentialsFromUserInfo(
        Uri.parse('https://us%40er:p%3Aw@a.example.com/f'),
      )!;
      expect(c.username, 'us@er');
      expect(c.password, 'p:w');
    });

    test('a token without password gives an empty password', () {
      final c = credentialsFromUserInfo(
        Uri.parse('https://tok@a.example.com/f'),
      )!;
      expect(c.username, 'tok');
      expect(c.password, '');
    });

    test(
      'a percent escape that is not valid UTF-8 returns null, never throws',
      () {
        expect(
          credentialsFromUserInfo(
            Uri.parse('https://us%FFer:pw@a.example.com/f'),
          ),
          isNull,
        );
        expect(
          credentialsFromUserInfo(
            Uri.parse('https://user:p%C3@a.example.com/f'),
          ),
          isNull,
        );
      },
    );
  });
}
