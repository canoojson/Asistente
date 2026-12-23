//
//  AgendaOrdenes.swift
//  Asistente
//
//  Consultar, borrar, mover y completar lo que hay en Calendario y Recordatorios.
//  Todo lo que cambia algo se confirma antes, diciendo exactamente qué es.
//

import EventKit
import Foundation

nonisolated struct Apunte: Sendable {
    let id: String
    let titulo: String
    let fecha: Date?
    let esEvento: Bool
    var descripcion: String { "«\(titulo)»" + (fecha.map { ", \(Fechas.decir($0))" } ?? "") }
}

extension Agenda {
    static func recordatorios() async -> [Apunte] {
        guard (try? await almacen.requestFullAccessToReminders()) == true else { return [] }
        let filtro = almacen.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let lista: [Apunte] = await withCheckedContinuation { c in
            almacen.fetchReminders(matching: filtro) { @Sendable r in
                c.resume(returning: (r ?? []).map {
                    Apunte(id: $0.calendarItemIdentifier, titulo: $0.title ?? "Sin título",
                           fecha: $0.dueDateComponents.flatMap { Calendar.current.date(from: $0) }, esEvento: false)
                })
            }
        }
        return lista.sorted { ($0.fecha ?? .distantFuture) < ($1.fecha ?? .distantFuture) }
    }

    /// Los de los próximos 90 días.
    private static func proximosEventos() async -> [Apunte] {
        guard (try? await almacen.requestFullAccessToEvents()) == true else { return [] }
        let hoy = Calendar.current.startOfDay(for: Date())
        return almacen.events(matching: almacen.predicateForEvents(withStart: hoy, end: hoy.addingTimeInterval(90 * 86_400), calendars: nil))
            .sorted { $0.startDate < $1.startDate }
            .compactMap { e in e.eventIdentifier.map { Apunte(id: $0, titulo: e.title ?? "Sin título", fecha: e.startDate, esEvento: true) } }
    }

    static func intentar(_ pregunta: String, _ t: String) async -> String? {
        if Ordenes.es(t, #"^(que|cuales son|dime|lee|leeme|ensename)( mis| los)? ?recordatorios( tengo| hay)?( pendientes)?$"#) {
            let r = await recordatorios()
            guard !r.isEmpty else { return "No tienes recordatorios pendientes." }
            return "Tienes \(r.count) \(r.count == 1 ? "recordatorio" : "recordatorios"): "
                + r.prefix(5).map { $0.titulo + ($0.fecha.map { ", \(Fechas.decir($0))" } ?? "") }.joined(separator: "; ")
                + (r.count > 5 ? "; y \(r.count - 5) más." : ".")
        }
        // El modelo la leía mal ("desde las 14:30 hasta el final, tienes vacaciones").
        let dia = #"(hoy|manana|pasado manana|el (lunes|martes|miercoles|jueves|viernes|sabado|domingo)|el \d{1,2}( de [a-z]+)?)"#
        if Ordenes.es(t, "^(y )?(que|tengo|hay|dime que|cuentame que)( (eventos?|citas?|planes))? ?(tengo|hay|algo)?( \(dia))?( (en|para) (la|mi|el) (agenda|calendario))?( (para )?\(dia))?$"),
           Ordenes.es(t, "\\b\(dia)\\b|agenda|calendario"), Ordenes.es(t, "tengo|hay") {
            return await contar(Fechas.entender(t) ?? Date())
        }
        let cosa = #"(recordatorio|evento|cita|reunión|reunion)"#
        if let que = Ordenes.captura(#"^(?:borra|elimina|quita|cancela|anula|bórrame)\s+(?:el|la|mi)\s+"# + cosa + #"\s+(?:de |del |con |para |que dice )?(?:la |el )?(.+)$"#, en: pregunta) {
            guard let a = await encontrar(que, recordatorio: t.contains("recordatorio")) else { return "No encuentro nada que se llame así." }
            return Confirmacion.pedir("¿Borro \(a.descripcion)?") { borrar(a) }
        }
        if let que = Ordenes.captura(#"^(?:marca|pon|da)(?:\s+como)?(?:\s+(?:hecho|completado|terminado))?\s+(?:el |mi )?recordatorio\s+(?:de |del )?(.+?)(?:\s+como\s+(?:hecho|completado|terminado))?$"#, en: pregunta),
           Ordenes.es(t, "hecho|completado|terminado") {
            guard let a = await encontrar(que, recordatorio: true) else { return "No encuentro ese recordatorio." }
            return Confirmacion.pedir("¿Marco como hecho \(a.descripcion)?") { completar(a) }
        }
        let mover = #"^(?:cambia|mueve|pasa|retrasa|adelanta|aplaza)\s+(?:el|la|mi)\s+"# + cosa + #"\s+(?:de |del |con )?(?:la |el )?(.+?)\s+(?:a la|a las|al|a|para el|para la|para)\s+(.+)$"#
        if Ordenes.es(t, "^(cambia|mueve|pasa|retrasa|adelanta|aplaza) (el|la|mi) (recordatorio|evento|cita|reunion)"),
           let r = try? NSRegularExpression(pattern: mover, options: .caseInsensitive),
           let m = r.firstMatch(in: pregunta, range: NSRange(pregunta.startIndex..., in: pregunta)),
           let rq = Range(m.range(at: 2), in: pregunta) {
            let resto = String(pregunta[rq.upperBound...])
            guard let a = await encontrar(String(pregunta[rq]), recordatorio: t.contains("recordatorio")) else { return "No encuentro nada que se llame así." }
            // El día que no diga, el que tenía; la hora que no diga, también.
            let cal = Calendar.current, antes = a.fecha ?? Date()
            let hora = Fechas.hora(resto) ?? (cal.component(.hour, from: antes), cal.component(.minute, from: antes))
            let dia = Fechas.entender(resto) ?? antes
            guard Fechas.hora(resto) != nil || Fechas.entender(resto) != nil,
                  let nueva = cal.date(bySettingHour: hora.0, minute: hora.1, second: 0, of: dia) else { return "No he entendido para cuándo." }
            return Confirmacion.pedir("¿Paso «\(a.titulo)» al \(Fechas.decir(nueva))?") { self.mover(a, a: nueva) }
        }
        return nil
    }

    /// La agenda de un día, dicha como la diría una persona.
    private static func contar(_ fecha: Date) async -> String {
        guard (try? await almacen.requestFullAccessToEvents()) == true else {
            return "No tengo permiso para Calendario. Actívalo en Ajustes del Sistema, Privacidad y seguridad, Calendarios."
        }
        let cal = Calendar.current, inicio = cal.startOfDay(for: fecha), fin = cal.date(byAdding: .day, value: 1, to: inicio)!
        let eventos = almacen.events(matching: almacen.predicateForEvents(withStart: inicio, end: fin, calendars: nil)).sorted { $0.startDate < $1.startDate }
        let cuando = cal.isDateInToday(inicio) ? "Hoy" : cal.isDateInTomorrow(inicio) ? "Mañana" : "El \(Fechas.decir(inicio, hora: false))"
        guard !eventos.isEmpty else { return "\(cuando) no tienes nada en el calendario." }
        // Los festivos salen una vez por cada calendario que los tenga.
        var vistos = Set<String>()
        let todos = eventos.map { e -> String in
            let titulo = e.title ?? "algo sin título"
            // Los que duran todo el día o vienen de días antes no tienen hora que decir.
            if e.isAllDay || e.startDate < inicio { return "\(titulo), todo el día" }
            let hora = e.startDate.formatted(.dateTime.hour().minute().locale(.init(identifier: "es_ES")))
            return "\(titulo), a \(hora.hasPrefix("1:") ? "la" : "las") \(hora)"
        }.filter { vistos.insert($0).inserted }
        let lista = todos.prefix(6)
        return "\(cuando) tienes " + lista.joined(separator: "; ") + (todos.count > 6 ? "; y \(todos.count - 6) más." : ".")
    }

    private static func encontrar(_ que: String, recordatorio: Bool) async -> Apunte? {
        let lista = recordatorio ? await recordatorios() : await proximosEventos()
        return Texto.masParecido(que, en: lista.map(\.titulo)).map { lista[$0] }
    }

    /// Un evento repetido comparte identificador: hay que coger el de ese día.
    private static func evento(_ a: Apunte) -> EKEvent? {
        guard let f = a.fecha else { return nil }
        return almacen.events(matching: almacen.predicateForEvents(withStart: f.addingTimeInterval(-60), end: f.addingTimeInterval(60), calendars: nil))
            .first { $0.eventIdentifier == a.id && $0.startDate == f }
    }

    private static func cambiar(_ bien: String, _ accion: () throws -> Bool) -> String {
        do { return try accion() ? bien : "Ya no lo encuentro." } catch {
            print("Agenda: \(error)")
            return "No he podido cambiarlo: \(error.localizedDescription)"
        }
    }

    private static func borrar(_ a: Apunte) -> String {
        cambiar("Borrado.") {
            if a.esEvento {
                guard let e = evento(a) else { return false }
                try almacen.remove(e, span: .thisEvent, commit: true)
            } else {
                guard let r = almacen.calendarItem(withIdentifier: a.id) as? EKReminder else { return false }
                try almacen.remove(r, commit: true)
            }
            return true
        }
    }

    private static func completar(_ a: Apunte) -> String {
        cambiar("Hecho, completado.") {
            guard let r = almacen.calendarItem(withIdentifier: a.id) as? EKReminder else { return false }
            r.isCompleted = true
            try almacen.save(r, commit: true)
            return true
        }
    }

    private static func mover(_ a: Apunte, a nueva: Date) -> String {
        cambiar("Cambiado al \(Fechas.decir(nueva)).") {
            if a.esEvento {
                guard let e = evento(a) else { return false }
                let dura = e.endDate.timeIntervalSince(e.startDate)
                e.startDate = nueva
                e.endDate = nueva.addingTimeInterval(dura)
                try almacen.save(e, span: .thisEvent, commit: true)
            } else {
                guard let r = almacen.calendarItem(withIdentifier: a.id) as? EKReminder else { return false }
                r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: nueva)
                r.alarms?.forEach(r.removeAlarm)
                r.addAlarm(EKAlarm(absoluteDate: nueva))
                try almacen.save(r, commit: true)
            }
            return true
        }
    }
}

extension Fechas {
    private static let numeros = ["una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8,
                                  "nueve": 9, "diez": 10, "once": 11, "doce": 12]
    static let patronHora = #"\b(?:a |para )?(?:las?|a) (\d{1,2}|una|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)(?::(\d{2}))?\b( y media| y cuarto| menos cuarto| y \d{1,2})?( de la (?:manana|tarde|noche|madrugada))?|\b(\d{1,2}):(\d{2})\b"#

    /// "a las cinco y media de la tarde" → (17, 30). Sin decir mañana o tarde, de 1 a 7 es por la tarde.
    static func hora(_ texto: String) -> (Int, Int)? {
        let t = " " + Apps.normalizar(texto)
        guard let r = try? NSRegularExpression(pattern: patronHora),
              let m = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        func g(_ i: Int) -> String? { Range(m.range(at: i), in: t).map { t[$0].trimmingCharacters(in: .whitespaces) } }
        if let h = g(5).flatMap({ Int($0) }), let min = g(6).flatMap({ Int($0) }) { return h < 24 && min < 60 ? (h, min) : nil }
        guard let dicho = g(1), var h = Int(dicho) ?? numeros[dicho], h < 24 else { return nil }
        var min = g(2).flatMap { Int($0) } ?? 0
        switch g(3) {
        case "y media": min = 30
        case "y cuarto": min = 15
        case "menos cuarto": min = 45; h -= 1
        case let otro?: min = Int(otro.dropFirst(2)) ?? min
        case nil: break
        }
        let franja = g(4) ?? ""
        if franja.hasSuffix("tarde") || franja.hasSuffix("noche") { if h < 12 { h += 12 } }
        else if franja.isEmpty, (1...7).contains(h), Int(dicho).map({ $0 < 8 }) ?? true { h += 12 }
        return min < 60 && h >= 0 ? (h % 24, min) : nil
    }
}
