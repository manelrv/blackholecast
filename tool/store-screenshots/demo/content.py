"""Fictional demo podcasts for the store screenshots.

Everything here is invented for BlackholeCast: names, hosts, descriptions and
scripts. Nothing is copied from a real show or person. Each podcast has a cover
(`covers/<slug>.svg`) and episodes; the first episode of each podcast is the
"featured" one with chapters and a transcript (its `script` is a list of
chapters, each a title and the sentences spoken in it). The other episodes
have a short spoken `script` of a few sentences.

Fields of an episode:
  title, days_ago (publication date relative to the generation day), minutes
  (length announced in the feed; the audio is padded with room tone to it),
  script (see above), summary.
"""

PODCASTS = [
    {
        "slug": "frecuencias",
        "title": "Frecuencias",
        "author": "Lucía Ferrer",
        "lang": "es",
        "voice": "Mónica",
        "category": "Science",
        "description": (
            "Cada semana, una ciudad escuchada con micrófonos y paciencia. "
            "Paisajes sonoros, grabaciones de campo y las historias de quienes "
            "viven dentro de ese ruido."
        ),
        "episodes": [
            {
                "title": "Cómo suena una ciudad dormida",
                "days_ago": 1,
                "minutes": 39,
                "summary": (
                    "Grabamos una ciudad entre las tres y las cinco de la "
                    "madrugada y descubrimos que nunca está en silencio."
                ),
                "script": [
                    ("Ciudad despierta", [
                        "Son las tres de la madrugada y la ciudad respira despacio.",
                        "Si cierras los ojos, escucharás un zumbido grave que no se detiene nunca.",
                    ]),
                    ("El zumbido", [
                        "Ese murmullo viene de los transformadores, de los ventiladores de los edificios y de una carretera lejana.",
                        "Los ingenieros lo llaman ruido de fondo, pero para nosotros es la nota más larga de la ciudad.",
                    ]),
                    ("Los que trabajan de noche", [
                        "Una panadera enciende el horno a las cuatro y media. Antes de ella, un camión de reparto cruza la plaza vacía.",
                        "Cada sonido nocturno cuenta una profesión que casi nadie ve.",
                    ]),
                    ("Primeros pájaros", [
                        "A las cinco llegan los primeros gorriones, y de pronto el zumbido parece más pequeño.",
                        "La ciudad dormida se acaba justo cuando empieza a ser escuchada.",
                    ]),
                ],
            },
            {
                "title": "El zumbido de las farolas",
                "days_ago": 8,
                "minutes": 27,
                "summary": "Medimos la frecuencia de las farolas de un barrio entero.",
                "script": [(None, [
                    "Hoy hablamos de las farolas de sodio y de las nuevas luces blancas.",
                    "Cada una zumba en una frecuencia distinta, y juntas forman un acorde extraño.",
                    "Salimos con el micrófono a buscar la farola que desafina.",
                ])],
            },
            {
                "title": "Mercado a las seis de la mañana",
                "days_ago": 15,
                "minutes": 33,
                "summary": "Cajas, carretillas y voces: el mercado antes de abrir.",
                "script": [(None, [
                    "Antes de abrir, el mercado es una orquesta que afina sus instrumentos.",
                    "Las cajas de fruta suenan como tambores de madera y las carretillas marcan el compás.",
                    "Esta semana escuchamos el mercado desde dentro de una cámara frigorífica.",
                ])],
            },
            {
                "title": "Tranvía, curva cerrada",
                "days_ago": 22,
                "minutes": 24,
                "summary": "El chirrido de una curva y la memoria de un barrio.",
                "script": [(None, [
                    "Hay curvas de tranvía que chirrían tanto que los vecinos ya no las oyen.",
                    "Una mujer nos cuenta que se mudó por el ruido, y que ahora lo echa de menos.",
                    "Seguimos esa línea hasta la última parada con los auriculares puestos.",
                ])],
            },
        ],
    },
    {
        "slug": "small-signals",
        "title": "Small Signals",
        "author": "Noor Haddad",
        "lang": "en",
        "voice": "Samantha",
        "category": "Science",
        "description": (
            "Short, curious conversations about the small measurements that "
            "change big ideas. Physics, biology and the people who notice "
            "what everyone else rounds away."
        ),
        "episodes": [
            {
                "title": "The clock that listens to the sea",
                "days_ago": 0,
                "minutes": 42,
                "summary": "Why a tiny quartz clock on a ship drifts with the tides.",
                "script": [
                    ("A stubborn error", [
                        "Every ship's clock drifts a little, and for years nobody could say why.",
                        "Then an oceanographer noticed that the error rose and fell with the tide.",
                    ]),
                    ("Pressure on a crystal", [
                        "A quartz crystal vibrates at a steady rate, but only if it stays the same size.",
                        "Seawater pressing on the hull squeezes it by a few parts in a billion.",
                    ]),
                    ("Turning noise into data", [
                        "Once the drift had a cause, it stopped being a flaw and became a measurement.",
                        "The clock was already a tide gauge. Nobody had thought to ask it.",
                    ]),
                    ("What we round away", [
                        "Most discoveries begin as an error bar that refuses to shrink.",
                        "Next week, we ask what else our instruments are quietly telling us.",
                    ]),
                ],
            },
            {
                "title": "Counting fireflies from space",
                "days_ago": 6,
                "minutes": 31,
                "summary": "A citizen science project turns a night sky into a census.",
                "script": [(None, [
                    "A group of volunteers counted fireflies in their gardens and uploaded the numbers.",
                    "Put together, the data revealed a pattern no single observer could see.",
                    "This week we follow one count from a backyard to a satellite map.",
                ])],
            },
            {
                "title": "Why ice is slippery, again",
                "days_ago": 13,
                "minutes": 28,
                "summary": "The textbook answer is wrong. The real one is stranger.",
                "script": [(None, [
                    "You probably learned that pressure melts the ice under your boots.",
                    "It turns out the surface of ice is already a thin layer of wobbling molecules.",
                    "We talk to a physicist who has spent twenty years looking at that layer.",
                ])],
            },
            {
                "title": "The seed vault of tiny things",
                "days_ago": 20,
                "minutes": 36,
                "summary": "Storing microbes, one freezer at a time.",
                "script": [(None, [
                    "Seeds get the headlines, but microbes may be the more urgent collection.",
                    "A lab in a quiet valley keeps thousands of strains alive at minus eighty degrees.",
                    "Today, a tour of the freezers and the person who knows each strain by name.",
                ])],
            },
        ],
    },
    {
        "slug": "hedgerow-hours",
        "title": "Hedgerow Hours",
        "author": "Marian Oakes",
        "lang": "en",
        "voice": "Daniel",
        "category": "Nature",
        "description": (
            "Slow field notes from the edges of fields: birds, bees, mud and "
            "weather. Recorded outdoors, one hedge at a time."
        ),
        "episodes": [
            {
                "title": "A wren in the blackthorn",
                "days_ago": 2,
                "minutes": 22,
                "summary": "The loudest small bird in the county, and where it hides.",
                "script": [
                    ("Before sunrise", [
                        "It is half past five, the grass is wet, and the hedge is already shouting.",
                        "The wren weighs about as much as a coin, and its song carries across the whole field.",
                    ]),
                    ("Finding the nest", [
                        "Males build several nests and let the female choose, like a row of tiny show homes.",
                        "We find one tucked in the ivy, no bigger than a fist.",
                    ]),
                    ("Winter shelter", [
                        "In a hard frost, wrens huddle together by the dozen in a single hollow.",
                        "A good hedge is not decoration. It is a village that never closes.",
                    ]),
                ],
            },
            {
                "title": "The long walk of a bumblebee",
                "days_ago": 9,
                "minutes": 19,
                "summary": "Following one queen across a spring afternoon.",
                "script": [(None, [
                    "A queen bumblebee wakes up alone and hungry, with a whole colony to build.",
                    "She visits hundreds of flowers before the sun goes down.",
                    "We followed her across two fields, trying not to lose her behind the gorse.",
                ])],
            },
            {
                "title": "Mud, a love letter",
                "days_ago": 16,
                "minutes": 17,
                "summary": "On boots, puddles and the secret life of a gateway.",
                "script": [(None, [
                    "Every gateway in the country has a patch of mud that is never quite dry.",
                    "Read it carefully and you can tell who passed by this week.",
                    "Fox, badger, heron and one very confident hen.",
                ])],
            },
            {
                "title": "Counting hedges with a tractor",
                "days_ago": 23,
                "minutes": 25,
                "summary": "A farmer and a map of every hedge on the hill.",
                "script": [(None, [
                    "Forty years ago, a farmer started drawing his hedges on a paper map.",
                    "Some disappeared, some thickened, and a few were planted again by his daughter.",
                    "This is the story of a map that kept growing.",
                ])],
            },
        ],
    },
    {
        "slug": "trac-i-mida",
        "title": "Traç i Mida",
        "author": "Jordi Vallbona",
        "lang": "ca",
        "voice": "Montse",
        "category": "Design",
        "description": (
            "Converses sobre disseny amb qui el fa cada dia: tipografia, "
            "senyalística, objectes quotidians i les decisions petites que "
            "ho canvien tot."
        ),
        "episodes": [
            {
                "title": "El cartell que ningú no veu",
                "days_ago": 3,
                "minutes": 34,
                "summary": "Un cartell d'estació i les cent decisions que amaga.",
                "script": [
                    ("Un cartell d'estació", [
                        "Passes per davant d'aquest cartell cada dia i mai no t'hi has fixat.",
                        "Això vol dir que el disseny funciona, i també que ningú no li ho agraeix.",
                    ]),
                    ("La lletra", [
                        "El tipus de lletra es va dibuixar perquè es llegeixi en un segon, amb pressa i amb mala llum.",
                        "Cada espai entre lletres s'ha mesurat amb una regla i amb molta paciència.",
                    ]),
                    ("El color", [
                        "El groc no és casual. És el color que l'ull troba primer a la penombra d'una andana.",
                        "Una dissenyadora ens explica com va defensar aquell groc davant del comitè.",
                    ]),
                    ("Quan es nota", [
                        "Un bon senyal només es nota quan falta, o quan algú es perd.",
                        "La setmana vinent parlem dels senyals que sí que volen ser vistos.",
                    ]),
                ],
            },
            {
                "title": "La cadira de la iaia",
                "days_ago": 10,
                "minutes": 29,
                "summary": "Per què algunes cadires duren cent anys.",
                "script": [(None, [
                    "Gairebé totes les cases tenen una cadira que ningú no gosa llençar.",
                    "Parlem amb un fuster que n'ha reparat més de dues mil.",
                    "Diu que una bona cadira s'acaba de dissenyar amb el pas del temps.",
                ])],
            },
            {
                "title": "Tipografia de barri",
                "days_ago": 17,
                "minutes": 26,
                "summary": "Rètols pintats a mà que s'estan acabant.",
                "script": [(None, [
                    "Al carrer hi ha rètols pintats a mà que ningú no ha tornat a repintar.",
                    "Un pintor jubilat ens ensenya com es fa una essa perfecta amb un sol traç.",
                    "Sortim a buscar les seves lletres pels carrers del barri.",
                ])],
            },
            {
                "title": "Un mapa per perdre's",
                "days_ago": 24,
                "minutes": 31,
                "summary": "El disseny de mapes que ensenyen menys.",
                "script": [(None, [
                    "Un bon mapa no ho mostra tot. Decideix què deixar fora.",
                    "Parlem d'un mapa de metro que va guanyar claredat perdent la geografia.",
                    "I d'un altre que va fer justament el contrari.",
                ])],
            },
        ],
    },
    {
        "slug": "tinta-y-ceniza",
        "title": "Tinta y Ceniza",
        "author": "Álvaro Quintana",
        "lang": "es",
        "voice": "Paulina",
        "category": "History",
        "description": (
            "Historias pequeñas de la historia grande. Cartas, archivos "
            "olvidados y objetos que sobrevivieron a casi todo, contadas "
            "sin prisa."
        ),
        "episodes": [
            {
                "title": "La carta que llegó cuarenta años tarde",
                "days_ago": 4,
                "minutes": 46,
                "summary": "Una carta perdida en una oficina de correos y la mujer que la esperó.",
                "script": [
                    ("Un sobre amarillo", [
                        "En 1973 una carta salió de un pueblo del norte con destino a un puerto lejano.",
                        "Nunca llegó. Cuarenta años después apareció detrás de un armario de la oficina de correos.",
                    ]),
                    ("La destinataria", [
                        "La mujer que debía recibirla vivía aún en la misma calle, ya muy mayor.",
                        "Abrió el sobre despacio, como quien levanta una piedra pesada.",
                    ]),
                    ("Lo que decía", [
                        "No eran grandes noticias. Hablaba del tiempo, de una cosecha y de una promesa pequeña.",
                        "Pero esa promesa explicaba una vida entera de silencios.",
                    ]),
                    ("El archivo", [
                        "Hoy esa carta se guarda en un archivo con miles de cartas perdidas.",
                        "La historia grande está hecha de papeles que casi nadie llegó a leer.",
                    ]),
                ],
            },
            {
                "title": "El cartógrafo que dibujó un río imaginario",
                "days_ago": 11,
                "minutes": 38,
                "summary": "Un error de mapa que duró dos siglos.",
                "script": [(None, [
                    "Durante dos siglos, los mapas de una región mostraban un río que no existía.",
                    "Lo dibujó un cartógrafo cansado, y los demás copiaron su trazo con respeto.",
                    "Hoy visitamos el lugar exacto donde debería estar ese río.",
                ])],
            },
            {
                "title": "Cenizas de una imprenta",
                "days_ago": 18,
                "minutes": 41,
                "summary": "Un taller de impresión y su último incendio.",
                "script": [(None, [
                    "Una imprenta familiar ardió una noche de invierno con todos sus moldes.",
                    "Entre las cenizas quedó un solo tipo de plomo, intacto, con una letra eñe.",
                    "Con ella se imprimió, años después, el primer cartel del barrio.",
                ])],
            },
            {
                "title": "Un faro sin marinero",
                "days_ago": 25,
                "minutes": 35,
                "summary": "El último farero y su diario de guardia.",
                "script": [(None, [
                    "El último farero de la costa escribió un diario durante treinta y un años.",
                    "Casi todas las entradas dicen lo mismo: niebla, viento, luz encendida.",
                    "Pero en las pequeñas diferencias se lee una vida.",
                ])],
            },
        ],
    },
]
