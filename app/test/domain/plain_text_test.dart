import 'package:blackholecast/domain/plain_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('removes tags and keeps the text', () {
    expect(plainTextFromHtml('<p>Hello <b>world</b></p>'), 'Hello world');
  });

  test('paragraphs and line breaks become line breaks', () {
    expect(plainTextFromHtml('<p>One</p><p>Two</p>'), 'One\nTwo');
    expect(plainTextFromHtml('One<br/>Two<br>Three'), 'One\nTwo\nThree');
  });

  test('decodes common and numeric entities', () {
    expect(
      plainTextFromHtml('Tom &amp; Jerry &lt;3 &#233; &#x41;'),
      'Tom & Jerry <3 é A',
    );
    expect(plainTextFromHtml('&unknown; &#0;'), '&unknown; &#0;');
  });

  test('collapses spaces and long runs of blank lines', () {
    expect(plainTextFromHtml('a   b\n\n\n\n\nc'), 'a b\n\nc');
  });

  test('plain text and empty input pass through', () {
    expect(plainTextFromHtml('Just text'), 'Just text');
    expect(plainTextFromHtml(''), '');
    expect(plainTextFromHtml('<p></p>'), '');
  });
}
