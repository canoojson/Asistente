//
//  Ubicacion.swift
//  Asistente
//
//  Dónde está el Mac, para el tiempo, los sitios cercanos y la salida de los viajes.
//  Se mira al hablarle (no de continuo) y se guarda solo en memoria.
//

import CoreLocation
import FoundationModels
import MapKit

nonisolated struct Lugar: Sendable {
    let ciudad: String
    let latitud: Double
    let longitud: Double
    var hora = Date()
}

@MainActor
enum Ubicacion {
    /// La última conocida; nil si no hay permiso o aún no se ha podido.
    static var actual: Lugar?

    private static let gestor = Gestor()
    private static var enCurso: Task<Void, Never>?
    private static let valeDurante: TimeInterval = 10 * 60

    /// Al arrancar, para que el aviso de macOS no salte mientras hablas.
    static func pedirPermiso() { gestor.pedirPermiso(); actualizar() }

    static func actualizar() {
        if let actual, Date().timeIntervalSince(actual.hora) < valeDurante { return }
        guard enCurso == nil else { return }
        enCurso = Task {
            defer { enCurso = nil }
            do {
                let sitio = try await gestor.localizar()
                let c = sitio.coordinate
                let ciudad = try await MKReverseGeocodingRequest(location: sitio)?.mapItems.first?
                    .addressRepresentations?.cityName
                guard let ciudad else { print("📍 Ubicado, pero sin saber la ciudad"); return }
                actual = Lugar(ciudad: ciudad, latitud: c.latitude, longitud: c.longitude)
                print("📍 \(ciudad)")
            } catch {
                print("📍 Sin ubicación: \(error)")
            }
        }
    }

    /// Le da un momento si se está mirando; si no llega, se sigue con lo que haya.
    static func esperar() async {
        actualizar()
        guard let enCurso else { return }
        _ = await conLimite(.seconds(2), Task { () async throws -> Bool in await enCurso.value; return true })
    }

    static func distancia(a otro: CLLocation) -> Double? {
        actual.map { CLLocation(latitude: $0.latitud, longitude: $0.longitud).distance(from: otro) }
    }
}

private final class Gestor: NSObject, CLLocationManagerDelegate {
    private let gestor = CLLocationManager()
    private var esperando: [CheckedContinuation<CLLocation, any Error>] = []

    override init() {
        super.init()
        gestor.delegate = self
        gestor.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func pedirPermiso() {
        if gestor.authorizationStatus == .notDetermined { gestor.requestWhenInUseAuthorization() }
    }

    func localizar() async throws -> CLLocation {
        if [.denied, .restricted].contains(gestor.authorizationStatus) { throw CLError(.denied) }
        return try await withCheckedThrowingContinuation {
            esperando.append($0)
            // Con el permiso aún sin contestar, se pide al concederlo (ver didChangeAuthorization).
            if gestor.authorizationStatus != .notDetermined { gestor.requestLocation() }
        }
    }

    private func terminar(_ r: Result<CLLocation, any Error>) {
        esperando.forEach { $0.resume(with: r) }
        esperando = []
    }

    // CoreLocation avisa en el hilo donde se creó el gestor: el principal.
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        MainActor.assumeIsolated {
            switch gestor.authorizationStatus {
            case .notDetermined: break
            case .denied, .restricted: terminar(.failure(CLError(.denied)))
            default: if !esperando.isEmpty { gestor.requestLocation() }
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations sitios: [CLLocation]) {
        guard let ultimo = sitios.last else { return }
        MainActor.assumeIsolated { terminar(.success(ultimo)) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: any Error) {
        MainActor.assumeIsolated { terminar(.failure(error)) }
    }
}

// MARK: - Sitios cerca

nonisolated struct BuscarSitiosCerca: Tool {
    let name = "buscarSitiosCerca"
    let description = "Busca sitios cerca del usuario en el mapa: restaurantes, farmacias, supermercados, gasolineras, tiendas… Devuelve nombre, dirección y distancia. Ya sabe dónde está el usuario."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Qué tipo de sitio o qué nombre, por ejemplo farmacia o restaurante japonés")
        let que: String
    }

    @concurrent func call(arguments a: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(a)") { return alto }
        return await Sitios.buscar(a.que)
    }
}

@MainActor
enum Sitios {
    static func buscar(_ que: String) async -> String {
        guard let aqui = Ubicacion.actual else {
            return "No sé dónde está el usuario. Dile que me dé permiso en Ajustes del Sistema, Privacidad y seguridad, Localización."
        }
        let peticion = MKLocalSearch.Request()
        peticion.naturalLanguageQuery = que
        peticion.region = MKCoordinateRegion(center: .init(latitude: aqui.latitud, longitude: aqui.longitud),
                                             latitudinalMeters: 3000, longitudinalMeters: 3000)
        do {
            let sitios = try await MKLocalSearch(request: peticion).start().mapItems
                .compactMap { s in Ubicacion.distancia(a: s.location).map { (s, $0) } }
                .filter { $0.1 < 30_000 }
                .sorted { $0.1 < $1.1 }
                .prefix(4)
            guard !sitios.isEmpty else { return "No encuentro \(que) cerca." }
            return "Cerca del usuario, de más a menos cerca: " + sitios.map { s, metros in
                let lejos = metros < 950 ? "\(max(Int(metros / 50) * 50, 50)) metros"
                    : "\((metros / 1000).formatted(.number.precision(.fractionLength(0...1)).locale(.init(identifier: "es_ES")))) kilómetros"
                return "\(s.name ?? "Sin nombre"), \(s.address?.shortAddress ?? "sin dirección"), a \(lejos)"
            }.joined(separator: "; ") + ". No sé los horarios."
        } catch {
            print("Mapas falló: \(error)")
            return "No he podido buscar en el mapa ahora mismo."
        }
    }
}
