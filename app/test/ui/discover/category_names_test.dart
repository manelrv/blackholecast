import 'package:blackholecast/ui/discover/category_names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('each level is translated and joined; case is ignored', () {
    expect(localizedCategoryName('History', 'es'), 'Historia');
    expect(localizedCategoryName('History', 'ca'), 'Història');
    expect(localizedCategoryName('Arts-Books', 'es'), 'Artes · Libros');
    expect(localizedCategoryName('arts-books', 'ca'), 'Arts · Llibres');
    expect(
      localizedCategoryName('Business-Non-Profit', 'es'),
      'Negocios · Sin ánimo de lucro',
    );
    expect(
      localizedCategoryName('Comedy-Stand-Up', 'ca'),
      'Comèdia · Monòlegs',
    );
  });

  test(
    'English, other languages and unknown names keep the directory name',
    () {
      expect(localizedCategoryName('Arts-Books', 'en'), 'Arts · Books');
      expect(localizedCategoryName('History', 'fr'), 'History');
      expect(localizedCategoryName('Zorp', 'es'), 'Zorp');
      expect(localizedCategoryName('Arts-Zorp', 'es'), 'Artes · Zorp');
    },
  );
}
