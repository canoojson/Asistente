//
//  Isla.swift
//  Asistente
//
//  La ventana que sale del notch. Es un panel transparente de tamaño fijo pegado arriba;
//  lo que crece y se encoge es el dibujo de dentro (VistaIsla).
//

import AppKit
import SwiftUI

@MainActor
@Observable
final class ModeloIsla {
    var abierta = false
    var fase = Fase.reposo
    var textoEnVivo = ""
    var respuesta = ""
    /// true: se ve la respuesta; false: lo que estás diciendo.
    var conRespuesta = false
    /// Parte de la respuesta ya leída en voz alta (0…1), para ir bajando el texto.
    var progreso = 0.0
    var ratonEncima = false
    /// Con el campo de texto puesto, en vez de escuchando.
    var escribiendo = false
    var borrador = ""
    /// Segundos que se queda la respuesta al acabar.
    @ObservationIgnored var espera = 4.0
    @ObservationIgnored var alEnviar: (String) -> Void = { _ in }
    @ObservationIgnored var alCancelarEscritura: () -> Void = {}
    var notch = CGSize(width: 200, height: 32)
    /// Sin notch (pantalla externa) la isla cerrada no mide nada: baja del borde.
    var hayNotch = true

    @ObservationIgnored let medidorMicro = Medidor()
    @ObservationIgnored let medidorVoz = Medidor()
    @ObservationIgnored var rect = CGRect.zero
    @ObservationIgnored var alPulsar: () -> Void = {}
}

@MainActor
final class Isla {
    static let tamano = CGSize(width: 680, height: 420)

    let modelo = ModeloIsla()
    private var panel: PanelIsla?
    private var cierre: Task<Void, Never>?
    private var monitores: [Any] = []

    func cambiar(a fase: Fase) {
        cierre?.cancel()
        dejarDeEscribir()
        if fase == .reposo {
            // Tras contestar, deja la respuesta un rato para acabar de leerla.
            let espera = modelo.conRespuesta ? modelo.espera : 0.0
            modelo.fase = .reposo
            cierre = Task { [weak self] in
                try? await Task.sleep(for: .seconds(espera))
                while let self, self.modelo.ratonEncima, espera > 0, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(0.5))
                }
                guard !Task.isCancelled else { return }
                await self?.replegar()
            }
        } else {
            modelo.conRespuesta = fase == .hablando
            modelo.fase = fase
            desplegar()
        }
    }

    /// Abre la isla con un campo para escribir la petición.
    func escribir() {
        cierre?.cancel()
        modelo.borrador = ""
        modelo.fase = .reposo
        modelo.escribiendo = true
        desplegar()
        panel?.makeKeyAndOrderFront(nil)
    }

    /// Devuelve el teclado a la app que lo tenía.
    private func dejarDeEscribir() {
        guard modelo.escribiendo else { return }
        modelo.escribiendo = false
        panel?.orderOut(nil)
        panel?.orderFrontRegardless()
    }

    /// La cierra ya, sin dejar la respuesta a la vista.
    func cerrar() {
        cierre?.cancel()
        dejarDeEscribir()
        cierre = Task { [weak self] in await self?.replegar() }
    }

    private func desplegar() {
        guard !modelo.abierta else { return }
        let panel = self.panel ?? PanelIsla(modelo: modelo)
        self.panel = panel
        colocar(panel)
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        vigilarRaton()
        // Un instante después, para que la primera vez se vea crecer desde el notch.
        cierre = Task { [modelo] in
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            modelo.abierta = true
        }
    }

    private func replegar() async {
        modelo.abierta = false
        try? await Task.sleep(for: .seconds(0.5))
        guard !Task.isCancelled else { return }
        monitores.forEach(NSEvent.removeMonitor)
        monitores = []
        modelo.ratonEncima = false
        panel?.orderOut(nil)
    }

    /// En la pantalla que tenga notch; si no hay (tapa cerrada), en la principal.
    private func colocar(_ panel: NSPanel) {
        let conNotch = NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
        guard let pantalla = conNotch ?? NSScreen.main ?? NSScreen.screens.first else { return }
        var centro = pantalla.frame.midX
        modelo.hayNotch = false
        modelo.notch = CGSize(width: 200, height: 32)
        if let izquierda = conNotch?.auxiliaryTopLeftArea, let derecha = conNotch?.auxiliaryTopRightArea {
            modelo.hayNotch = true
            modelo.notch = CGSize(width: derecha.minX - izquierda.maxX, height: pantalla.safeAreaInsets.top)
            centro = (izquierda.maxX + derecha.minX) / 2
        }
        panel.setFrame(CGRect(x: centro - Self.tamano.width / 2, y: pantalla.frame.maxY - Self.tamano.height,
                              width: Self.tamano.width, height: Self.tamano.height), display: true)
    }

    /// El panel es más grande que la isla: solo recibe clics con el ratón sobre lo negro,
    /// para no estorbar a la barra de menús ni a lo que haya debajo.
    private func vigilarRaton() {
        guard monitores.isEmpty else { return }
        let revisar = { [weak self] in
            guard let self, let panel = self.panel else { return }
            let raton = NSEvent.mouseLocation
            let punto = CGPoint(x: raton.x - panel.frame.minX, y: panel.frame.maxY - raton.y)
            let dentro = self.modelo.abierta && self.modelo.rect.contains(punto)
            if dentro != self.modelo.ratonEncima { self.modelo.ratonEncima = dentro }
            panel.ignoresMouseEvents = !dentro
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { _ in revisar() }) {
            monitores.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { revisar(); return $0 }) {
            monitores.append(local)
        }
    }
}

private final class PanelIsla: NSPanel {
    private let modelo: ModeloIsla
    override var canBecomeKey: Bool { modelo.escribiendo }

    init(modelo: ModeloIsla) {
        self.modelo = modelo
        super.init(contentRect: CGRect(origin: .zero, size: Isla.tamano),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let vista = VistaAnfitriona(rootView: VistaIsla(modelo: modelo))
        vista.safeAreaRegions = [] // si no, SwiftUI aparta el contenido del notch
        vista.sizingOptions = []
        contentView = vista
    }

    // macOS baja las ventanas para que no tapen la barra de menús; esta sí debe taparla.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class VistaAnfitriona: NSHostingView<VistaIsla> {
    // Que el primer clic ya cuente aunque la app no esté activa.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
