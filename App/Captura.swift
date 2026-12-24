import SwiftUI
#if !targetEnvironment(simulator)
import RoomPlan
import simd

/// Pantalla de escaneo: usa la vista de RoomPlan, con la guía de Apple en vivo.
struct PantallaCaptura: View {
    var alTerminar: (Datos, CapturedRoom) -> Void
    @Environment(\.dismiss) private var cerrar
    @StateObject private var captura = Captura()

    init(alTerminar: @escaping (Datos, CapturedRoom) -> Void) { self.alTerminar = alTerminar }

    static var disponible: Bool { RoomCaptureSession.isSupported }

    var body: some View {
        ZStack {
            VistaRoomPlan(captura: captura).ignoresSafeArea()
            VStack {
                HStack {
                    Button("Cancelar") { captura.cancelar(); cerrar() }
                        .buttonStyle(.borderedProminent).tint(.black.opacity(0.6))
                    Spacer()
                }
                Spacer()
                if captura.procesando {
                    ProgressView("Armando el plano…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                } else {
                    Button { captura.terminar() } label: {
                        Label("Terminar", systemImage: "checkmark").font(.headline).padding(.horizontal, 24).padding(.vertical, 8)
                    }.buttonStyle(.borderedProminent)
                }
            }.padding()
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            captura.alTerminar = { d, r in alTerminar(d, r); cerrar() }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .alert("No se pudo escanear", isPresented: Binding(get: { captura.falla != nil }, set: { if !$0 { captura.falla = nil } })) {
            Button("Volver") { captura.cancelar(); cerrar() }
        } message: { Text(captura.falla ?? "") }
    }
}

private struct VistaRoomPlan: UIViewRepresentable {
    let captura: Captura
    func makeUIView(context: Context) -> RoomCaptureView {
        let v = RoomCaptureView(frame: .zero)
        v.delegate = captura
        captura.vista = v
        v.captureSession.run(configuration: RoomCaptureSession.Configuration())
        return v
    }
    func updateUIView(_ v: RoomCaptureView, context: Context) {}
    static func dismantleUIView(_ v: RoomCaptureView, coordinator: ()) { v.captureSession.stop() }
}

@objc(Captura)
final class Captura: NSObject, ObservableObject, RoomCaptureViewDelegate {
    @Published var procesando = false
    @Published var falla: String?
    weak var vista: RoomCaptureView?
    var alTerminar: ((Datos, CapturedRoom) -> Void)?
    private var cancelado = false
    private var listo = false

    override init() { super.init() }
    // RoomCaptureViewDelegate exige NSCoding, pero nunca se archiva.
    required init?(coder: NSCoder) { super.init() }
    func encode(with coder: NSCoder) {}

    func terminar() { procesando = true; vista?.captureSession.stop() }
    func cancelar() { cancelado = true; vista?.captureSession.stop() }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if cancelado { return false }
        let motivo = error?.localizedDescription
        DispatchQueue.main.async {
            self.procesando = true
            guard let motivo else { return }
            // Con error a veces igual llega un resultado parcial: se espera un poco antes de avisar.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                if !self.listo && !self.cancelado { self.falla = "\(motivo)\n\nRevisá en Configuración que Relevador tenga permiso de cámara y que haya buena luz." }
            }
        }
        return true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async {
            if self.cancelado || self.listo { return }
            self.listo = true
            if processedResult.walls.isEmpty {
                self.falla = (error?.localizedDescription ?? "No se detectaron muros.") + "\n\nProbá de nuevo, más despacio y apuntando a las esquinas."
            } else {
                self.alTerminar?(Datos(processedResult), processedResult)
            }
        }
    }
}

extension Datos {
    /// RoomPlan usa y hacia arriba. En planta: x = x, y = -z (visto desde arriba, sin espejar).
    init(_ r: CapturedRoom) {
        let piso = r.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.min() ?? 0
        func abertura(_ s: CapturedRoom.Surface) -> Abertura {
            let c = s.transform.columns.3, u = s.transform.columns.0
            return Abertura(id: s.identifier.uuidString, x: Double(c.x), y: Double(-c.z), ux: Double(u.x), uy: Double(-u.z),
                            ancho: Double(s.dimensions.x), alto: Double(s.dimensions.y),
                            base: Double(c.y - s.dimensions.y / 2 - piso), muro: s.parentIdentifier?.uuidString)
        }
        muros = r.walls.map { s in
            let c = s.transform.columns.3, u = s.transform.columns.0
            return Muro(id: s.identifier.uuidString, x: Double(c.x), y: Double(-c.z), ux: Double(u.x), uy: Double(-u.z),
                        ancho: Double(s.dimensions.x), alto: Double(s.dimensions.y))
        }
        puertas = r.doors.map(abertura)
        ventanas = r.windows.map(abertura)
        vanos = r.openings.map(abertura)
        muebles = r.objects.map { o in
            let c = o.transform.columns.3, u = o.transform.columns.0
            return Mueble(x: Double(c.x), y: Double(-c.z), ux: Double(u.x), uy: Double(-u.z),
                          ancho: Double(o.dimensions.x), fondo: Double(o.dimensions.z), nombre: Datos.nombre(o.category))
        }
        curvos = r.walls.contains { $0.curve != nil }
        areaPiso = r.floors.reduce(0) { total, f in
            let p = f.polygonCorners
            guard p.count > 2 else { return total + Double(f.dimensions.x * f.dimensions.y) }
            var s = simd_float3(repeating: 0)
            for i in p.indices { s += simd_cross(p[i], p[(i + 1) % p.count]) }
            return total + Double(simd_length(s) / 2)
        }
    }

    static func nombre(_ c: CapturedRoom.Object.Category) -> String {
        switch c {
        case .storage: return "Guardado"
        case .refrigerator: return "Heladera"
        case .stove: return "Cocina"
        case .bed: return "Cama"
        case .sink: return "Pileta"
        case .washerDryer: return "Lavarropas"
        case .toilet: return "Inodoro"
        case .bathtub: return "Bañera"
        case .oven: return "Horno"
        case .dishwasher: return "Lavavajillas"
        case .table: return "Mesa"
        case .sofa: return "Sillón"
        case .chair: return "Silla"
        case .fireplace: return "Hogar"
        case .television: return "TV"
        case .stairs: return "Escalera"
        @unknown default: return "Objeto"
        }
    }
}
#endif
