//
//  Recomendaciones.swift
//  Asistente
//
//  "Recomiéndame una película". Los modelos locales se inventan títulos y autores, así que salen de
//  esta lista: se elige al azar entre las del género que pidas, sin repetir. Para añadir, una línea más.
//

import Foundation

nonisolated enum Recomendaciones {
    struct Obra { let clase, titulo, autor, generos, motivo: String }

    /// clase | título | autor | géneros | por qué
    static let obras: [Obra] = """
    pelicula|El laberinto del fauno|Guillermo del Toro|fantasia drama española|mezcla la posguerra con un cuento oscuro que no se olvida
    pelicula|Los otros|Alejandro Amenábar|terror suspense española|da miedo sin enseñar casi nada
    pelicula|Tesis|Alejandro Amenábar|suspense terror española|te tiene en tensión de principio a fin
    pelicula|El orfanato|J. A. Bayona|terror drama española|asusta y emociona a partes iguales
    pelicula|REC|Jaume Balagueró y Paco Plaza|terror española|es puro agobio dentro de un edificio
    pelicula|Celda 211|Daniel Monzón|accion suspense drama española|un motín carcelario que no da respiro
    pelicula|La isla mínima|Alberto Rodríguez|suspense policiaca española|un caso turbio en las marismas del Guadalquivir
    pelicula|El verdugo|Luis García Berlanga|comedia clasica española|humor negro que sigue siendo actual
    pelicula|El día de la bestia|Álex de la Iglesia|comedia terror española|un cura busca al Anticristo en Madrid, y es divertidísima
    pelicula|Campeones|Javier Fesser|comedia española|te ríes mucho y sales contento
    pelicula|Ocho apellidos vascos|Emilio Martínez-Lázaro|comedia romantica española|perfecta para reírse sin pensar
    pelicula|Volver|Pedro Almodóvar|drama comedia española|Penélope Cruz está inmensa
    pelicula|Relatos salvajes|Damián Szifron|comedia suspense argentina|seis historias de gente que pierde los papeles
    pelicula|El secreto de sus ojos|Juan José Campanella|suspense drama romantica argentina|un crimen, un amor pendiente y un final tremendo
    pelicula|Mad Max: Furia en la carretera|George Miller|accion ciencia-ficcion|es una persecución de dos horas rodada de maravilla
    pelicula|Jungla de cristal|John McTiernan|accion navidad|el molde de todo el cine de acción que vino después
    pelicula|Matrix|las hermanas Wachowski|accion ciencia-ficcion|sigue siendo tan ingeniosa como el primer día
    pelicula|Gladiator|Ridley Scott|accion historica drama|venganza y épica en la antigua Roma
    pelicula|Heat|Michael Mann|accion policiaca|un duelo entre Al Pacino y Robert De Niro
    pelicula|En busca del arca perdida|Steven Spielberg|aventuras accion familiar|la aventura perfecta, sin un minuto de más
    pelicula|Origen|Christopher Nolan|ciencia-ficcion accion suspense|un robo dentro de los sueños
    pelicula|Interstellar|Christopher Nolan|ciencia-ficcion drama|un viaje espacial que en el fondo va de un padre y su hija
    pelicula|Blade Runner|Ridley Scott|ciencia-ficcion clasica|se pregunta qué nos hace humanos, y es preciosa de ver
    pelicula|La llegada|Denis Villeneuve|ciencia-ficcion drama|unos extraterrestres y una lingüista que intenta entenderlos
    pelicula|Alien, el octavo pasajero|Ridley Scott|terror ciencia-ficcion clasica|miedo puro en una nave sin salida
    pelicula|El resplandor|Stanley Kubrick|terror clasica|un hotel vacío que pone los pelos de punta
    pelicula|Déjame salir|Jordan Peele|terror suspense|empieza incómoda y acaba dando mucho miedo
    pelicula|El silencio de los corderos|Jonathan Demme|suspense terror policiaca|cada escena de Hannibal Lecter es una lección
    pelicula|Seven|David Fincher|suspense policiaca|dos policías, siete pecados y un final famoso
    pelicula|Puñales por la espalda|Rian Johnson|suspense comedia policiaca|un misterio a lo Agatha Christie con mucha gracia
    pelicula|La vida de Brian|Monty Python|comedia clasica|humor absurdo que no envejece
    pelicula|Atrapado en el tiempo|Harold Ramis|comedia romantica|un mismo día repetido mil veces, y nunca cansa
    pelicula|El gran hotel Budapest|Wes Anderson|comedia aventuras|es elegante, rápida y muy divertida
    pelicula|Intocable|Olivier Nakache y Éric Toledano|comedia drama francesa|una amistad improbable que te alegra el día
    pelicula|El Padrino|Francis Ford Coppola|drama clasica|una familia de la mafia contada como una tragedia
    pelicula|Cadena perpetua|Frank Darabont|drama|amistad y esperanza en una cárcel
    pelicula|Parásitos|Bong Joon-ho|suspense drama coreana|cambia de tono varias veces y siempre acierta
    pelicula|¡Olvídate de mí!|Michel Gondry|romantica ciencia-ficcion drama|una pareja se borra de la memoria
    pelicula|Antes del amanecer|Richard Linklater|romantica|dos desconocidos paseando una noche por Viena
    pelicula|La vida es bella|Roberto Benigni|drama comedia historica italiana|te hace reír y llorar en la misma escena
    pelicula|El viaje de Chihiro|Hayao Miyazaki|animacion fantasia familiar japonesa|un mundo de espíritus lleno de imaginación
    pelicula|Coco|Lee Unkrich|animacion familiar|música, familia y un final que emociona
    pelicula|WALL·E|Andrew Stanton|animacion familiar ciencia-ficcion|casi sin palabras, cuenta una historia de amor preciosa
    pelicula|Klaus|Sergio Pablos|animacion familiar navidad española|una historia de Navidad dibujada de maravilla
    pelicula|La princesa prometida|Rob Reiner|aventuras comedia familiar fantasia|espadas, humor y frases que se te quedan
    serie|Breaking Bad|Vince Gilligan|drama suspense|un profesor de química se va convirtiendo en otra persona
    serie|Los Soprano|David Chase|drama policiaca|un mafioso que va al psicólogo, y todo lo demás
    serie|The Wire|David Simon|drama policiaca|retrata una ciudad entera, sin buenos ni malos
    serie|Chernobyl|Craig Mazin|drama historica|son cinco capítulos que te dejan sin aliento
    serie|Dark|Baran bo Odar y Jantje Friese|ciencia-ficcion suspense alemana|viajes en el tiempo para ver tomando notas
    serie|Black Mirror|Charlie Brooker|ciencia-ficcion suspense|cada capítulo es una historia distinta sobre la tecnología
    serie|Stranger Things|los hermanos Duffer|ciencia-ficcion terror aventuras|misterio y nostalgia de los ochenta
    serie|Sherlock|Mark Gatiss y Steven Moffat|suspense policiaca|Sherlock Holmes en el Londres de hoy
    serie|The Office|Greg Daniels|comedia|la oficina más incómoda y graciosa de la tele
    serie|Aquí no hay quien viva|Alberto y Laura Caballero|comedia española|una comunidad de vecinos que sigue haciendo gracia
    serie|Vergüenza|Juan Cavestany y Álvaro Fernández-Armero|comedia española|humor de taparse los ojos
    serie|Antidisturbios|Rodrigo Sorogoyen e Isabel Peña|drama policiaca suspense española|son seis capítulos de tensión continua
    serie|El Ministerio del Tiempo|Javier y Pablo Olivares|aventuras historica ciencia-ficcion española|viajes por la historia de España con mucho humor
    serie|Arcane|Christian Linke y Alex Yee|animacion accion fantasia|es espectacular aunque no conozcas el videojuego
    serie|La maldición de Hill House|Mike Flanagan|terror drama|una familia marcada por una casa
    libro|La sombra del viento|Carlos Ruiz Zafón|misterio suspense española|un libro olvidado y un secreto en la Barcelona de posguerra
    libro|Cien años de soledad|Gabriel García Márquez|clasica drama fantasia|siete generaciones de una familia en Macondo
    libro|1984|George Orwell|ciencia-ficcion clasica|sigue dando miedo por lo cerca que queda
    libro|Fundación|Isaac Asimov|ciencia-ficcion clasica|la caída y el renacer de un imperio galáctico
    libro|El marciano|Andy Weir|ciencia-ficcion aventuras comedia|un astronauta abandonado que se salva a base de ingenio y chistes
    libro|El nombre del viento|Patrick Rothfuss|fantasia aventuras|la vida de una leyenda contada por él mismo
    libro|El Hobbit|J. R. R. Tolkien|fantasia aventuras familiar clasica|la mejor puerta de entrada a la Tierra Media
    libro|Y no quedó ninguno|Agatha Christie|suspense policiaca clasica misterio|diez invitados en una isla, y van cayendo uno a uno
    libro|It|Stephen King|terror|es largo, pero los personajes se te quedan para siempre
    libro|Drácula|Bram Stoker|terror clasica|contado con cartas y diarios, y todavía inquieta
    libro|Sin noticias de Gurb|Eduardo Mendoza|comedia española ciencia-ficcion|un extraterrestre perdido en Barcelona; se lee en una tarde
    libro|Los santos inocentes|Miguel Delibes|drama clasica española|es corto, duro y está escrito de maravilla
    libro|Patria|Fernando Aramburu|drama española historica|dos familias vascas separadas por el terrorismo
    libro|Los pilares de la Tierra|Ken Follett|historica aventuras|la construcción de una catedral que no puedes soltar
    libro|Orgullo y prejuicio|Jane Austen|romantica clasica comedia|ingenio y romance a partes iguales
    juego|The Legend of Zelda: Breath of the Wild|Nintendo|aventuras fantasia|explorar nunca había sido tan libre
    juego|Portal 2|Valve|puzles comedia ciencia-ficcion|puzles ingeniosos con un guion divertidísimo
    juego|The Last of Us|Naughty Dog|terror drama accion|una historia que emociona como una buena película
    juego|Hollow Knight|Team Cherry|accion aventuras dificil|un mundo subterráneo precioso y exigente
    juego|Stardew Valley|ConcernedApe|tranquilo|llevar una granja es lo más relajante que hay
    juego|Hades|Supergiant Games|accion|cada intento de escapar del infierno cuenta algo nuevo
    juego|Blasphemous|The Game Kitchen|accion dificil española|imaginería de la Semana Santa andaluza en un juego de acción
    """.split(separator: "\n").compactMap { linea in
        let p = linea.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        return p.count == 5 ? Obra(clase: p[0], titulo: p[1], autor: p[2], generos: p[3], motivo: p[4]) : nil
    }

    private static let clases = [("pelicula", #"\b(pelis?|peliculas?|cine)\b"#), ("serie", #"\bseries?\b"#), ("libro", #"\b(libros?|novelas?|leer)\b"#), ("juego", #"\b(juegos?|videojuegos?)\b"#)]
    private static let generos = [
        ("terror", "terror|miedo|susto"), ("comedia", "comedia|risa|reir|graciosa|gracioso|divertid|humor"), ("accion", "accion|tiros|peleas"),
        ("ciencia-ficcion", "ciencia ficcion|sci-?fi|espacio|futur|extraterrestre|robots"), ("suspense", "suspense|thriller|intriga|misterio|tension"),
        ("romantica", "romantic|amor"), ("drama", "drama|triste|llorar|emotiv"), ("animacion", "animacion|animad|dibujos|anime"),
        ("familiar", "familia|ninos|infantil|hijos"), ("aventuras", "aventura"), ("fantasia", "fantasia|fantastic|magia"), ("historica", "historic|epoca|guerra"),
        ("policiaca", "policiac|policias|crimen|asesin|detective"), ("clasica", "clasic|antigu"), ("navidad", "navid"), ("puzles", "puzle|puzzle"),
        ("tranquilo", "tranquil|relaj"), ("española", "espanol"), ("argentina", "argentin"), ("francesa", "frances"), ("italiana", "italian"),
        ("japonesa", "japones"), ("coreana", "corean"), ("alemana", "aleman"),
    ]

    /// Lo último que se pidió, para entender "otra" o "de acción". Se olvida a los 5 minutos.
    @MainActor private static var ultimo: (hora: Date, clase: String, generos: [String])?
    @MainActor private static var dichas: [String] = []

    @MainActor static func intentar(_ pregunta: String) -> String? {
        let t = Apps.normalizar(pregunta)
        let clase = clases.first { Ordenes.es(t, $0.1) }?.0
        let pedidos = generos.filter { Ordenes.es(t, $0.1) }.map(\.0)
        let pide = Ordenes.es(t, #"\b(recomienda(me|nos)?|(re)?comiend[ao]me|recomiendes|recomendarme|recomendacion|sugiere(me)?|aconsejame|que (pelicula|peli|serie|libro|juego) (veo|vemos|leo|puedo|me recomiendas))\b"#)
        if pide, let clase { return elegir(clase, pedidos) }
        guard let u = ultimo, Date().timeIntervalSince(u.hora) < 300, t.split(separator: " ").count <= 10,
              !Ordenes.es(t, #"^(pon|ponme|abre|busca|quien|cuando|donde|que|cuanto|por que)\b"#) else { ultimo = nil; return nil }
        let otra = Ordenes.es(t, #"\b(otr[oa]|ya (la|lo) (he|vi|conozco|lei)|no me (gusta|apetece|convence)|es[ao] no)\b"#)
        guard otra || pide || clase != nil && pedidos.isEmpty == false || !pedidos.isEmpty && Ordenes.es(t, #"^(no,? |y |mejor |pues |vale,? )*(una?|algo|de|del|prefiero|que|mas|alguna)\b"#) else { ultimo = nil; return nil }
        return elegir(clase ?? u.clase, pedidos.isEmpty ? u.generos : pedidos)
    }

    @MainActor private static func elegir(_ clase: String, _ pedidos: [String]) -> String {
        ultimo = (Date(), clase, pedidos)
        func vale(_ o: Obra) -> Bool { o.clase == clase && Set(pedidos).isSubset(of: Set(o.generos.split(separator: " ").map(String.init))) }
        let todas = obras.filter(vale)
        guard !todas.isEmpty else { return "No tengo ninguna así en mi lista. Si quieres, pídeme otro género, o di «busca en internet» y lo que te apetezca." }
        let nuevas = todas.filter { !dichas.contains($0.titulo) }
        if nuevas.isEmpty { dichas.removeAll { d in todas.contains { $0.titulo == d } } }
        guard let o = (nuevas.isEmpty ? todas : nuevas).randomElement() else { return "" }
        dichas.append(o.titulo)
        return (nuevas.isEmpty ? "De esas ya te las he dicho todas; vuelvo a empezar. " : "") + "Te recomiendo «\(o.titulo)», de \(o.autor): \(o.motivo)."
    }
}
