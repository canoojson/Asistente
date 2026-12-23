//
//  VistaIsla.swift
//  Asistente
//
//  El dibujo de la isla: el notch se ensancha con un icono a un lado y ondas al otro,
//  y crece hacia abajo cuando hay texto que enseñar.
//

import SwiftUI

struct VistaIsla: View {
    let modelo: ModeloIsla
    @Environment(\.accessibilityReduceMotion) private var menosMovimiento
    @State private var altoTexto: CGFloat = 0
    @State private var posicion = ScrollPosition(edge: .top)
    @FocusState private var campo: Bool

    private static let altoMaximo: CGFloat = 200

    private var texto: String { modelo.conRespuesta ? modelo.respuesta : modelo.textoEnVivo }
    private var conTexto: Bool { modelo.abierta && (modelo.escribiendo || !texto.isEmpty) }

    private var ancho: CGFloat {
        guard modelo.abierta else { return modelo.notch.width }
        return modelo.notch.width + (conTexto ? 260 : 150)
    }

    private var alto: CGFloat {
        guard modelo.abierta else { return modelo.hayNotch ? modelo.notch.height : 0 }
        return modelo.notch.height + (modelo.escribiendo ? 50 : conTexto ? min(altoTexto, Self.altoMaximo) + 26 : 4)
    }

    private var muelle: Animation {
        menosMovimiento ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.74)
    }

    var body: some View {
        let forma = FormaNotch(arriba: modelo.abierta ? 10 : 0, abajo: modelo.abierta ? (conTexto ? 26 : 18) : 10)

        ZStack(alignment: .top) {
            Resplandor(fase: modelo.fase, medidor: medidor, forma: forma, quieto: menosMovimiento)
                .opacity(modelo.abierta && modelo.fase != .reposo ? 1 : 0)
            forma.fill(.black)
            VStack(spacing: 0) {
                franja
                if modelo.escribiendo { escritura } else { contenido }
            }
            .opacity(modelo.abierta ? 1 : 0)
            .clipShape(forma)
        }
        .frame(width: ancho, height: alto)
        .contentShape(forma)
        .onTapGesture { punto in
            if !modelo.escribiendo { modelo.alPulsar() }
            // Escribiendo, solo cierra el lado de la ✕: pinchar junto al texto no debe perderlo.
            else if punto.y < modelo.notch.height, punto.x > ancho / 2 { modelo.alCancelarEscritura() }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { modelo.rect = $0 }
        .animation(muelle, value: modelo.abierta)
        .animation(muelle, value: conTexto)
        .animation(muelle, value: altoTexto)
        .animation(.easeInOut(duration: 0.3), value: modelo.fase)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private var medidor: Medidor { modelo.fase == .escuchando ? modelo.medidorMicro : modelo.medidorVoz }

    /// Lo que asoma a los lados del notch.
    private var franja: some View {
        HStack(spacing: 0) {
            Image(systemName: modelo.escribiendo ? "keyboard" : modelo.fase.iconoIsla)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(modelo.fase.colores[0])
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, isActive: modelo.fase == .pensando)
                .frame(maxWidth: .infinity)
            Color.clear.frame(width: modelo.notch.width)
            ZStack {
                if modelo.ratonEncima && modelo.fase != .escuchando {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    Ondas(fase: modelo.fase, medidor: medidor)
                        .frame(width: 34, height: 20)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: modelo.notch.height)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(modelo.fase.texto)
    }

    private var escritura: some View {
        TextField("Pídeme algo…", text: Bindable(modelo).borrador)
            .textFieldStyle(.plain)
            .font(.system(size: 15, weight: .medium, design: .rounded))
            .foregroundStyle(.white)
            .focused($campo)
            .frame(width: modelo.notch.width + 200)
            .padding(.top, 10)
            .onAppear { campo = true }
            .onSubmit {
                let t = modelo.borrador.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty { modelo.alCancelarEscritura() } else { modelo.alEnviar(t) }
            }
            .onExitCommand { modelo.alCancelarEscritura() }
    }

    private var contenido: some View {
        ScrollView {
            Text(texto)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(modelo.conRespuesta ? 0.95 : 0.7))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { altoTexto = $0 }
        }
        // Ancho fijo: si siguiera a la animación, el texto cambiaría de renglones al crecer.
        .frame(width: modelo.notch.width + 200)
        .scrollIndicators(.never)
        .scrollPosition($posicion)
        .frame(height: min(altoTexto, Self.altoMaximo))
        .mask {
            // Si no cabe entero, se desvanece por los bordes en vez de cortarse a media línea.
            let borde = altoTexto > Self.altoMaximo ? 0.09 : 0
            LinearGradient(stops: [.init(color: .black.opacity(borde > 0 && modelo.progreso > 0 ? 0 : 1), location: 0),
                                   .init(color: .black, location: borde), .init(color: .black, location: 1 - borde),
                                   .init(color: .black.opacity(borde > 0 && modelo.progreso < 1 ? 0 : 1), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .padding(.top, 8)
        .onChange(of: modelo.progreso) { bajar() }
        .onChange(of: altoTexto) { bajar() }
    }

    /// Dictando, siempre lo último; contestando, por donde vaya la voz (salvo que estés leyendo tú).
    private func bajar() {
        let sobra = max(altoTexto - Self.altoMaximo, 0)
        guard !(modelo.conRespuesta && modelo.ratonEncima) else { return }
        let destino = modelo.conRespuesta
            ? min(max(altoTexto * modelo.progreso - Self.altoMaximo / 3, 0), sobra)
            : sobra
        withAnimation(.easeInOut(duration: 0.6)) { posicion.scrollTo(y: destino) }
    }
}

private extension Fase {
    var iconoIsla: String {
        switch self {
        case .escuchando: "mic.fill"
        case .pensando: "sparkles"
        case .hablando, .reposo: "speaker.wave.2.fill"
        }
    }

    var colores: [Color] {
        switch self {
        case .escuchando: [.cyan, .blue]
        case .pensando: [.purple, .pink]
        case .hablando: [.mint, .cyan]
        case .reposo: [.gray, .gray]
        }
    }
}

/// Rectángulo pegado al borde de arriba: esquinas superiores hacia fuera, como el notch.
private struct FormaNotch: Shape {
    var arriba: CGFloat
    var abajo: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(arriba, abajo) }
        set { arriba = newValue.first; abajo = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let a = min(max(arriba, 0), r.height / 2)
        let b = min(max(abajo, 0), r.height - a, r.width / 2 - a)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + a, y: r.minY + a), control: CGPoint(x: r.minX + a, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + a, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + a + b, y: r.maxY), control: CGPoint(x: r.minX + a, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - a - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - a, y: r.maxY - b), control: CGPoint(x: r.maxX - a, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - a, y: r.minY + a))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - a, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Amortigua el volumen entre fotogramas: sube rápido y baja despacio.
private final class Suavizado {
    private var actual = 0.0
    private var ultimo: Date?

    func avanzar(hacia meta: Double, en fecha: Date) -> Double {
        let paso = min(fecha.timeIntervalSince(ultimo ?? fecha), 0.1)
        ultimo = fecha
        actual += (meta - actual) * (1 - exp(-paso * (meta > actual ? 22 : 7)))
        return actual
    }
}

private struct Ondas: View {
    let fase: Fase
    let medidor: Medidor
    @State private var suavizado = Suavizado()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: fase == .reposo)) { linea in
            let nivel = suavizado.avanzar(hacia: Double(medidor.valor), en: linea.date)
            let t = linea.date.timeIntervalSinceReferenceDate
            Canvas { lienzo, tam in
                let barras = 6, grosor = 3.0
                let hueco = (tam.width - Double(barras) * grosor) / Double(barras - 1)
                for i in 0..<barras {
                    let x = Double(i)
                    let altura: Double = switch fase {
                    case .reposo: 0.12
                    case .pensando: 0.2 + 0.4 * pow(max(sin(t * 5 - x * 0.8), 0), 2)
                    case .escuchando, .hablando:
                        // Un vaivén mínimo para que se note viva aunque haya silencio.
                        0.16 + 0.06 * sin(t * 3 + x) + nivel * (0.45 + 0.35 * sin(t * (9 + x) + x * 1.9))
                    }
                    let h = max(tam.height * min(altura, 1), grosor)
                    let barra = CGRect(x: x * (grosor + hueco), y: (tam.height - h) / 2, width: grosor, height: h)
                    lienzo.fill(Path(roundedRect: barra, cornerRadius: grosor / 2),
                                with: .linearGradient(Gradient(colors: fase.colores), startPoint: .zero,
                                                      endPoint: CGPoint(x: tam.width, y: tam.height)))
                }
            }
        }
    }
}

/// Halo de color por detrás de la isla, que respira con el volumen.
/// El trazo desenfocado no cambia: solo se anima la opacidad, que la hace la gráfica.
/// (Girando el degradado se redibujaba entero en cada fotograma: medio núcleo de CPU.)
private struct Resplandor: View {
    let fase: Fase
    let medidor: Medidor
    let forma: FormaNotch
    let quieto: Bool
    @State private var suavizado = Suavizado()

    var body: some View {
        ZStack {
            halo(grosor: 5, desenfoque: 7).opacity(0.7)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: fase == .reposo || quieto)) { linea in
                let nivel = suavizado.avanzar(hacia: Double(medidor.valor), en: linea.date)
                let pulso = fase == .pensando ? 0.5 + 0.5 * sin(linea.date.timeIntervalSinceReferenceDate * 4) : nivel
                halo(grosor: 11, desenfoque: 11).opacity(quieto ? 0 : pulso)
            }
        }
    }

    private func halo(grosor: CGFloat, desenfoque: CGFloat) -> some View {
        forma
            .stroke(LinearGradient(colors: [fase.colores[0], fase.colores[1], fase.colores[0]],
                                   startPoint: .leading, endPoint: .trailing), lineWidth: grosor)
            .blur(radius: desenfoque)
    }
}
