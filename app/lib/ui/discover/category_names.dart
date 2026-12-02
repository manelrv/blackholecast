/// The Podcast Index categories (`categories/list`) named in the app's
/// languages. Podcast Index names them in English only; the canonical English
/// name stays the identity (matching, cache, requests) and this table is only
/// what is shown. A name it does not know shows as the directory spells it.
///
/// Keys are the lower-case English names of one level ("Arts-Books" is the two
/// levels "arts" and "books"); values are (Spanish, Catalan).
const _names = <String, (String, String)>{
  'arts': ('Artes', 'Arts'),
  'books': ('Libros', 'Llibres'),
  'design': ('Diseño', 'Disseny'),
  'fashion & beauty': ('Moda y belleza', 'Moda i bellesa'),
  'food': ('Gastronomía', 'Gastronomia'),
  'performing arts': ('Artes escénicas', 'Arts escèniques'),
  'visual arts': ('Artes visuales', 'Arts visuals'),
  'business': ('Negocios', 'Negocis'),
  'careers': ('Carreras profesionales', 'Carreres professionals'),
  'entrepreneurship': ('Emprendimiento', 'Emprenedoria'),
  'investing': ('Inversión', 'Inversió'),
  'management': ('Gestión', 'Gestió'),
  'marketing': ('Marketing', 'Màrqueting'),
  'non-profit': ('Sin ánimo de lucro', 'Sense ànim de lucre'),
  'comedy': ('Comedia', 'Comèdia'),
  'interviews': ('Entrevistas', 'Entrevistes'),
  'improv': ('Improvisación', 'Improvisació'),
  'stand-up': ('Monólogos', 'Monòlegs'),
  'education': ('Educación', 'Educació'),
  'courses': ('Cursos', 'Cursos'),
  'how to': ('Guías prácticas', 'Guies pràctiques'),
  'language learning': ('Aprendizaje de idiomas', "Aprenentatge d'idiomes"),
  'self-improvement': ('Superación personal', 'Superació personal'),
  'fiction': ('Ficción', 'Ficció'),
  'comedy fiction': ('Ficción cómica', 'Ficció còmica'),
  'drama': ('Drama', 'Drama'),
  'science fiction': ('Ciencia ficción', 'Ciència-ficció'),
  'government': ('Gobierno', 'Govern'),
  'history': ('Historia', 'Història'),
  'health & fitness': ('Salud y bienestar', 'Salut i benestar'),
  'alternative health': ('Salud alternativa', 'Salut alternativa'),
  'fitness': ('Ejercicio', 'Exercici'),
  'medicine': ('Medicina', 'Medicina'),
  'mental health': ('Salud mental', 'Salut mental'),
  'nutrition': ('Nutrición', 'Nutrició'),
  'sexuality': ('Sexualidad', 'Sexualitat'),
  'kids & family': ('Infancia y familia', 'Infants i família'),
  'education for kids': ('Educación infantil', 'Educació infantil'),
  'parenting': ('Crianza', 'Criança'),
  'pets & animals': ('Mascotas y animales', 'Mascotes i animals'),
  'stories for kids': ('Cuentos infantiles', 'Contes infantils'),
  'leisure': ('Ocio', 'Oci'),
  'animation & manga': ('Animación y manga', 'Animació i manga'),
  'automotive': ('Automoción', 'Automoció'),
  'aviation': ('Aviación', 'Aviació'),
  'crafts': ('Manualidades', 'Manualitats'),
  'games': ('Juegos', 'Jocs'),
  'hobbies': ('Aficiones', 'Aficions'),
  'home & garden': ('Casa y jardín', 'Casa i jardí'),
  'video games': ('Videojuegos', 'Videojocs'),
  'music': ('Música', 'Música'),
  'music commentary': ('Comentario musical', 'Comentari musical'),
  'music history': ('Historia de la música', 'Història de la música'),
  'music interviews': ('Entrevistas musicales', 'Entrevistes musicals'),
  'news': ('Noticias', 'Notícies'),
  'business news': ('Noticias de negocios', 'Notícies de negocis'),
  'daily news': ('Noticias diarias', 'Notícies diàries'),
  'entertainment news': (
    'Noticias de entretenimiento',
    "Notícies d'entreteniment",
  ),
  'news commentary': ('Análisis de actualidad', "Anàlisi d'actualitat"),
  'politics': ('Política', 'Política'),
  'sports news': ('Noticias deportivas', 'Notícies esportives'),
  'tech news': ('Noticias de tecnología', 'Notícies de tecnologia'),
  'religion & spirituality': (
    'Religión y espiritualidad',
    'Religió i espiritualitat',
  ),
  'buddhism': ('Budismo', 'Budisme'),
  'christianity': ('Cristianismo', 'Cristianisme'),
  'hinduism': ('Hinduismo', 'Hinduisme'),
  'islam': ('Islam', 'Islam'),
  'judaism': ('Judaísmo', 'Judaisme'),
  'religion': ('Religión', 'Religió'),
  'spirituality': ('Espiritualidad', 'Espiritualitat'),
  'science': ('Ciencia', 'Ciència'),
  'astronomy': ('Astronomía', 'Astronomia'),
  'chemistry': ('Química', 'Química'),
  'earth sciences': ('Ciencias de la Tierra', 'Ciències de la Terra'),
  'life sciences': ('Ciencias de la vida', 'Ciències de la vida'),
  'mathematics': ('Matemáticas', 'Matemàtiques'),
  'natural sciences': ('Ciencias naturales', 'Ciències naturals'),
  'nature': ('Naturaleza', 'Natura'),
  'physics': ('Física', 'Física'),
  'social sciences': ('Ciencias sociales', 'Ciències socials'),
  'society & culture': ('Sociedad y cultura', 'Societat i cultura'),
  'documentary': ('Documental', 'Documental'),
  'personal journals': ('Diarios personales', 'Diaris personals'),
  'philosophy': ('Filosofía', 'Filosofia'),
  'places & travel': ('Lugares y viajes', 'Llocs i viatges'),
  'relationships': ('Relaciones', 'Relacions'),
  'sports': ('Deportes', 'Esports'),
  'baseball': ('Béisbol', 'Beisbol'),
  'basketball': ('Baloncesto', 'Bàsquet'),
  'cricket': ('Críquet', 'Críquet'),
  'fantasy sports': ('Deportes de fantasía', 'Esports de fantasia'),
  'football': ('Fútbol americano', 'Futbol americà'),
  'golf': ('Golf', 'Golf'),
  'hockey': ('Hockey', 'Hoquei'),
  'rugby': ('Rugby', 'Rugbi'),
  'running': ('Running', 'Córrer'),
  'soccer': ('Fútbol', 'Futbol'),
  'swimming': ('Natación', 'Natació'),
  'tennis': ('Tenis', 'Tennis'),
  'volleyball': ('Voleibol', 'Voleibol'),
  'wilderness': ('Naturaleza salvaje', 'Natura salvatge'),
  'wrestling': ('Lucha libre', 'Lluita lliure'),
  'technology': ('Tecnología', 'Tecnologia'),
  'true crime': ('Crimen real', 'Crim real'),
  'tv & film': ('TV y cine', 'TV i cinema'),
  'after shows': ('Después del programa', 'Després del programa'),
  'film history': ('Historia del cine', 'Història del cinema'),
  'film interviews': ('Entrevistas de cine', 'Entrevistes de cinema'),
  'film reviews': ('Críticas de cine', 'Crítiques de cinema'),
  'tv reviews': ('Críticas de TV', 'Crítiques de TV'),
};

/// The name of a Podcast Index category as shown in [languageCode] (`en`,
/// `es`, `ca`): each level translated when known, else as the directory has
/// it; levels joined by " · " ("Arts-Books" reads "Artes · Libros"). English
/// and any other language show the directory's own names.
String localizedCategoryName(String name, String languageCode) {
  final parts = name.split('-');
  final shown = <String>[];
  for (var i = 0; i < parts.length; i++) {
    // "Non-Profit", "Stand-Up" and "Self-Improvement" hold the separator.
    if (i + 1 < parts.length) {
      final joined = '${parts[i]}-${parts[i + 1]}';
      if (_names.containsKey(joined.trim().toLowerCase())) {
        shown.add(_translate(joined, languageCode));
        i++;
        continue;
      }
    }
    shown.add(_translate(parts[i], languageCode));
  }
  return shown.join(' · ');
}

String _translate(String level, String languageCode) {
  final names = _names[level.trim().toLowerCase()];
  if (names == null) return level.trim();
  return switch (languageCode) {
    'es' => names.$1,
    'ca' => names.$2,
    _ => level.trim(),
  };
}
