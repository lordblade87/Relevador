import SwiftUI
#if !targetEnvironment(simulator)
import AVFoundation
import RealityKit

/// Lleva el escaneo de un objeto: fotos guiadas y después el modelo 3D, todo en el teléfono.
@MainActor
final class FlujoObjeto: ObservableObject {
    @Published var sesion: ObjectCaptureSession?
    @Published var avance: Double?
    @Published var falla: String?
    @Published var menu = false
    @Published var vueltas = 0
    @Published var volteado = false
    private let fotos: URL
    private let modelo: URL
    private let control: URL
    private var tarea: Task<Void, Never>?
    private var terminado = false
    var alTerminar: ((_ incompleto: Bool) -> Void)?

    static var disponible: Bool { ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported }

    init(fotos: URL, modelo: URL, id: UUID) {
        self.fotos = fotos
        self.modelo = modelo
        control = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Control-\(id.uuidString)", isDirectory: true)
    }

    func empezar(deMas: Bool) async {
        guard sesion == nil else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            falla = "Relevador no tiene permiso de cámara. Activalo en Configuración > Apps > Relevador."; return
        }
        do {
            for u in [fotos, control] {
                try? FileManager.default.removeItem(at: u)
                try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            }
            var c = ObjectCaptureSession.Configuration()
            c.checkpointDirectory = control
            c.isOverCaptureEnabled = deMas
            let s = ObjectCaptureSession()
            s.start(imagesDirectory: fotos, configuration: c)
            sesion = s
        } catch { falla = error.localizedDescription }
    }

    func abrirMenu() { guard !menu else { return }; sesion?.pause(); menu = true }
    func seguir() { sesion?.resume(); menu = false }
    func otraAltura() { vueltas += 1; sesion?.beginNewScanPass(); seguir() }
    func yaDiVuelta() { vueltas += 1; volteado = true; sesion?.beginNewScanPassAfterFlip(); seguir() }
    func terminar() { vueltas += 1; menu = false; sesion?.finish() }

    func cancelar() {
        terminado = true
        sesion?.cancel(); sesion = nil
        tarea?.cancel()
    }

    /// Arma el modelo con las fotos. Con "sensible" busca más puntos en objetos lisos.
    func reconstruir(sensible: Bool = false) {
        guard tarea == nil else { return }
        sesion = nil // libera la cámara y la memoria antes de reconstruir
        avance = 0
        let fotos = self.fotos, modelo = self.modelo, control = self.control
        tarea = Task { [weak self] in
            var incompleto = false
            do {
                try? FileManager.default.removeItem(at: modelo)
                var c = PhotogrammetrySession.Configuration()
                if sensible {
                    c.featureSensitivity = .high
                } else if FileManager.default.fileExists(atPath: control.path) {
                    c.checkpointDirectory = control
                }
                let s = try PhotogrammetrySession(input: fotos, configuration: c)
                try s.process(requests: [.modelFile(url: modelo, detail: .reduced)])
                try await withTaskCancellationHandler {
                    for try await o in s.outputs {
                        switch o {
                        case .requestProgress(_, fractionComplete: let f): self?.avance = f
                        case .requestError(_, let e): throw e
                        case .stitchingIncomplete: incompleto = true
                        case .processingCancelled: throw CancellationError()
                        case .processingComplete: return
                        default: break
                        }
                    }
                } onCancel: { s.cancel() }
                guard let self, !self.terminado else { return }
                guard FileManager.default.fileExists(atPath: modelo.path) else { throw Falla(texto: "No se generó el modelo.") }
                try? FileManager.default.removeItem(at: control)
                self.terminado = true
                self.alTerminar?(incompleto)
            } catch {
                guard let self, !self.terminado else { return }
                self.tarea = nil
                self.falla = "No se pudo armar el modelo: \(error.localizedDescription)\n\nLas fotos quedaron guardadas. Podés reintentar desde la ficha del objeto."
            }
        }
    }

    static func consejo(_ f: Set<ObjectCaptureSession.Feedback>) -> String? {
        if f.contains(.environmentTooDark) { return "Está muy oscuro: prendé más luces" }
        if f.contains(.outOfFieldOfView) { return "Apuntá al objeto" }
        if f.contains(.objectTooClose) { return "Alejate un poco" }
        if f.contains(.objectTooFar) { return "Acercate un poco" }
        if f.contains(.movingTooFast) { return "Más despacio" }
        if f.contains(.environmentLowLight) { return "Falta luz: va a salir mejor con más" }
        if f.contains(.overCapturing) { return "Ya hay fotos de más: las extra solo sirven en la PC" }
        if f.contains(.objectNotDetected) { return "No detecté el objeto: ajustá la caja a mano" }
        return nil
    }
}

@MainActor
struct PantallaObjeto: View {
    enum Modo { case escanear(deMas: Bool), reconstruir(sensible: Bool) }
    let modo: Modo
    enum Resultado { case listo(volteado: Bool, incompleto: Bool), soloFotos, cancelado }
    let alTerminar: (Resultado) -> Void
    @StateObject private var flujo: FlujoObjeto
    @State private var confirmar = false

    init(modo: Modo, fotos: URL, modelo: URL, id: UUID, alTerminar: @escaping (Resultado) -> Void) {
        self.modo = modo
        self.alTerminar = alTerminar
        _flujo = StateObject(wrappedValue: FlujoObjeto(fotos: fotos, modelo: modelo, id: id))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let s = flujo.sesion {
                ObjectCaptureView(session: s).ignoresSafeArea()
                controles(s)
                    .onChange(of: s.userCompletedScanPass) { _, completo in if completo { flujo.abrirMenu() } }
                    .onChange(of: s.state) { _, e in
                        if case .completed = e { flujo.reconstruir() }
                        if case .failed(let error) = e { flujo.falla = "Se cortó el escaneo: \(error.localizedDescription)" }
                    }
            } else if let a = flujo.avance {
                reconstruyendo(a)
            } else { ProgressView().tint(.white) }
        }
        .environment(\.colorScheme, .dark)
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            flujo.alTerminar = { incompleto in alTerminar(.listo(volteado: flujo.volteado, incompleto: incompleto)) }
            switch modo {
            case .escanear(let deMas): await flujo.empezar(deMas: deMas)
            case .reconstruir(let sensible): flujo.reconstruir(sensible: sensible)
            }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .alert("No se pudo", isPresented: Binding(get: { flujo.falla != nil }, set: { if !$0 { flujo.falla = nil } })) {
            Button("Volver") { salir() }
        } message: { Text(flujo.falla ?? "") }
        .confirmationDialog("¿Salir del escaneo?", isPresented: $confirmar, titleVisibility: .visible) {
            Button("Salir", role: .destructive) { salir() }
        } message: { Text(flujo.avance == nil ? "Se pierde lo escaneado." : "Las fotos quedan guardadas para reintentar.") }
    }

    private func salir() { flujo.cancelar(); alTerminar(flujo.avance == nil ? .cancelado : .soloFotos) }

    @ViewBuilder private func controles(_ s: ObjectCaptureSession) -> some View {
        VStack {
            HStack {
                Button("Cancelar") { confirmar = true }.buttonStyle(.bordered)
                Spacer()
                if case .capturing = s.state {
                    Text("\(s.numberOfShotsTaken) de \(s.maximumNumberOfInputImages) fotos").font(.subheadline.monospacedDigit())
                        .padding(8).background(.regularMaterial, in: Capsule())
                }
            }
            if let c = FlujoObjeto.consejo(s.feedback) {
                Text(c).font(.headline).padding(10).background(.orange.opacity(0.9), in: Capsule()).foregroundStyle(.black)
            }
            Spacer()
            if flujo.menu { menuVuelta(s) } else { botones(s) }
        }.padding()
    }

    @ViewBuilder private func botones(_ s: ObjectCaptureSession) -> some View {
        switch s.state {
        case .initializing: ProgressView("Iniciando cámara…")
        case .ready:
            cartel("Apuntá al centro del objeto, a unos 30 a 60 cm")
            principal("Detectar objeto") { if !s.startDetecting() { flujo.objectWillChange.send() } }
        case .detecting:
            cartel("Ajustá la caja: que entre todo el objeto y nada más. Arrastrá los bordes si hace falta.")
            HStack {
                Button("Volver a detectar") { _ = s.resetDetection() }.buttonStyle(.bordered)
                principal("Empezar") { s.startCapturing() }
            }
        case .capturing:
            cartel("Caminá despacio alrededor hasta completar el círculo")
            HStack {
                Button { s.requestImageCapture() } label: { Label("Foto", systemImage: "camera") }
                    .buttonStyle(.bordered).disabled(!s.canRequestImageCapture)
                Button("Opciones") { flujo.abrirMenu() }.buttonStyle(.borderedProminent)
            }
        case .finishing, .completed: ProgressView("Guardando fotos…")
        case .failed: EmptyView()
        @unknown default: EmptyView()
        }
    }

    @ViewBuilder private func menuVuelta(_ s: ObjectCaptureSession) -> some View {
        let noVoltear = s.feedback.contains(.objectNotFlippable)
        VStack(alignment: .leading, spacing: 12) {
            Text(s.userCompletedScanPass ? "¡Vuelta \(flujo.vueltas + 1) completa!" : "Escaneo en pausa").font(.title3.bold())
            Text("Para imprimir bien conviene hacer 3 vueltas. Sin dar vuelta el objeto, la cara de abajo queda plana.").font(.subheadline)
            if noVoltear {
                Label("Este objeto es muy liso: mejor no darlo vuelta. Hacé otra vuelta a distinta altura.", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
            }
            Button { flujo.otraAltura() } label: { fila("Otra vuelta, más alto o más bajo", "arrow.up.and.down") }
            Button { flujo.yaDiVuelta() } label: { fila("Ya lo di vuelta: escanear abajo", "arrow.triangle.2.circlepath") }
            Text("Acostalo o ponelo al revés antes de tocar este botón.").font(.caption).foregroundStyle(.secondary)
            Button { flujo.terminar() } label: { fila("Terminar y armar el modelo", "checkmark") }.tint(.green).disabled(s.numberOfShotsTaken < 20)
            if !s.userCompletedScanPass { Button("Seguir con esta vuelta") { flujo.seguir() }.frame(maxWidth: .infinity) }
        }
        .buttonStyle(.borderedProminent)
        .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func fila(_ t: String, _ i: String) -> some View { Label(t, systemImage: i).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4) }
    private func cartel(_ t: String) -> some View { Text(t).multilineTextAlignment(.center).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) }
    private func principal(_ t: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Text(t).font(.headline).padding(.horizontal, 20).padding(.vertical, 6) }.buttonStyle(.borderedProminent)
    }

    private func reconstruyendo(_ a: Double) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "cube.transparent").font(.system(size: 60))
            Text("Armando el modelo 3D").font(.title2.bold())
            ProgressView(value: a).frame(width: 240)
            Text("\(Int(a * 100)) %").monospacedDigit()
            Text("Puede tardar varios minutos. Dejá la app abierta y la pantalla prendida: si salís, se corta.").multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Cancelar") { confirmar = true }.buttonStyle(.bordered)
        }.foregroundStyle(.white).padding(30)
    }
}
#endif
