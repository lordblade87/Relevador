import SceneKit
import SwiftUI

struct ObjetoView: View {
    @EnvironmentObject private var biblioteca: BibliotecaObjetos
    @State private var objeto: Objeto
    private let guardable: Bool
    @State private var cruda: MallaCruda?
    @State private var lista: MallaLista?
    @State private var calculando = true
    @State private var original = false
    @State private var ajustes = false
    @State private var armandoZip = false
    @State private var falla: String?
    @State private var archivo: Archivo?
    @State private var rehacer: Rehacer?
    @State private var borrarFotos = false
    struct Rehacer: Identifiable { let sensible: Bool; var id: Bool { sensible } }

    init(objeto: Objeto, guardable: Bool = true) {
        _objeto = State(initialValue: objeto)
        self.guardable = guardable
    }

    private var nFotos: Int { guardable ? biblioteca.cantidadFotos(objeto.id) : 0 }
    private var url: URL? { biblioteca.modelo(objeto) }

    var body: some View {
        VStack(spacing: 0) {
            if url == nil {
                ContentUnavailableView {
                    Label("Falta armar el modelo", systemImage: "cube.transparent")
                } description: { Text("Hay \(nFotos) fotos guardadas.") } actions: {
                    if nFotos > 0 { Button("Armar el modelo") { rehacer = Rehacer(sensible: false) }.buttonStyle(.borderedProminent) }
                }
            } else {
                Picker("Vista", selection: $original) { Text("Para imprimir").tag(false); Text("Escaneo original").tag(true) }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
                ZStack {
                    if original, let url { VisorOriginal(url: url).id(objeto.fecha) } else { VisorMalla(malla: lista) }
                    if calculando { ProgressView("Reparando la malla…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) }
                }
                if let lista { ficha(lista) }
            }
        }
        .navigationTitle(objeto.nombre).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { ajustes = true } label: { Label("Ajustes", systemImage: "slider.horizontal.3") }.disabled(lista == nil)
            Menu {
                Button("STL para imprimir", systemImage: "printer") { exportarSTL() }.disabled(lista == nil || calculando)
                if let url, !objeto.importado, guardable { Button("Original con color (USDZ)", systemImage: "paintpalette") { archivo = Archivo(url: url) } }
                if nFotos > 0 {
                    Section("\(nFotos) fotos") {
                        Button("Fotos para la PC (ZIP)", systemImage: "photo.stack") { exportarFotos() }
                        Button("Armar el modelo de nuevo", systemImage: "arrow.clockwise") { rehacer = Rehacer(sensible: false) }
                        Button("Armar de nuevo (objeto liso)", systemImage: "sparkles") { rehacer = Rehacer(sensible: true) }
                        Button("Borrar las fotos", systemImage: "trash", role: .destructive) { borrarFotos = true }
                    }
                }
            } label: { Label("Exportar", systemImage: "square.and.arrow.up") }
        }
        .overlay { if armandoZip { ProgressView("Preparando las fotos…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
        .sheet(isPresented: $ajustes) { if let lista { AjustesObjeto(objeto: $objeto, malla: lista) } }
        .sheet(item: $archivo) { Compartir(url: $0.url) }
        .alert("Error", isPresented: Binding(get: { falla != nil }, set: { if !$0 { falla = nil } })) { Button("OK") {} } message: { Text(falla ?? "") }
        .confirmationDialog("¿Borrar las fotos?", isPresented: $borrarFotos, titleVisibility: .visible) {
            Button("Borrar fotos", role: .destructive) { biblioteca.borrarFotos(objeto) }
        } message: { Text("El modelo queda, pero no vas a poder armarlo de nuevo ni mandarlas a la PC.") }
        #if !targetEnvironment(simulator)
        .fullScreenCover(item: $rehacer) { r in
            // Se arma en un archivo aparte: si falla, queda el modelo anterior.
            let nuevo = biblioteca.carpeta(objeto.id).appendingPathComponent("Nuevo.usdz")
            PantallaObjeto(modo: .reconstruir(sensible: r.sensible), fotos: biblioteca.fotos(objeto.id), modelo: nuevo, id: objeto.id) { r in
                rehacer = nil
                guard case .listo(_, let incompleto) = r else { return }
                do {
                    let destino = biblioteca.carpeta(objeto.id).appendingPathComponent("Original.usdz")
                    if FileManager.default.fileExists(atPath: destino.path) { try FileManager.default.removeItem(at: destino) }
                    try FileManager.default.moveItem(at: nuevo, to: destino)
                    cruda = nil; objeto.archivo = "Original.usdz"; objeto.fecha = Date()
                    if incompleto { falla = avisoIncompleto }
                } catch { falla = error.localizedDescription }
            }
        }
        #endif
        .onChange(of: objeto.nombre) { guardar() }
        .onChange(of: objeto.fecha) { guardar() }
        .task(id: Clave(o: objeto.opciones, a: objeto.archivo, f: objeto.fecha)) { await calcular() }
    }

    private struct Clave: Equatable { var o: OpcionesObjeto; var a: String?; var f: Date }

    private func ficha(_ m: MallaLista) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: "%.1f × %.1f × %.1f mm", m.ancho, m.fondo, m.alto)).font(.title3.bold().monospacedDigit())
            let cm3 = m.c.volumen / 1000
            Text(String(format: "%.1f cm³ · hasta %.0f g de PLA si va macizo", cm3, cm3 * 1.24)).font(.subheadline).foregroundStyle(.secondary)
            if m.c.hermetica == 1 { Label("Malla cerrada, lista para el slicer", systemImage: "checkmark.seal.fill").foregroundStyle(.green) }
            else { Label("La malla quedó con errores: que el slicer la repare", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            if m.c.huecos > 0 && guardable { Text("Se taparon \(m.c.huecos) huecos del escaneo.").font(.footnote).foregroundStyle(.secondary) }
            Label(Impresora.texto(m), systemImage: Impresora.entra(m) ? "checkmark.circle" : "xmark.circle").font(.subheadline).foregroundStyle(Impresora.entra(m) ? Color.primary : Color.red)
            if objeto.opciones.escala == 1 && !objeto.importado {
                Label("Falta ajustar la medida con calibre (en Ajustes)", systemImage: "ruler").font(.subheadline).foregroundStyle(.orange)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding()
    }

    private func guardar() { if guardable { biblioteca.guardar(objeto) } }

    private func calcular() async {
        guard let url else { return }
        guardar()
        try? await Task.sleep(for: .milliseconds(250)) // junta cambios seguidos
        if Task.isCancelled { return }
        calculando = true
        let previa = cruda, o = objeto.opciones
        let r = await Task.detached(priority: .userInitiated) { () -> Result<(MallaCruda, MallaLista), Error> in
            Result { let m = try previa ?? MallaCruda.leer(url); return (m, try MallaLista.preparar(m, o)) }
        }.value
        if Task.isCancelled { return }
        calculando = false
        switch r {
        case .success(let (m, l)): cruda = m; lista = l
        case .failure(let e): falla = e.localizedDescription
        }
    }

    private func exportarSTL() {
        guard let lista else { return }
        do {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(nombreLimpio(objeto.nombre, siVacio: "Objeto") + ".stl")
            try lista.escribirSTL(u); archivo = Archivo(url: u)
        } catch { falla = error.localizedDescription }
    }

    private func exportarFotos() {
        armandoZip = true
        let carpeta = biblioteca.fotos(objeto.id), nombre = nombreLimpio(objeto.nombre, siVacio: "Objeto")
        Task {
            let r = await Task.detached { Result { try zipDeFotos(carpeta, nombre: nombre) } }.value
            armandoZip = false
            switch r { case .success(let u): archivo = Archivo(url: u); case .failure(let e): falla = e.localizedDescription }
        }
    }
}

let avisoIncompleto = "Una parte de las fotos no se pudo unir. Puede faltar un lado del objeto: revisalo antes de imprimir."

/// Camas de las impresoras, en mm.
enum Impresora {
    static let lista: [(nombre: String, x: Float, y: Float, z: Float)] = [("AD5X", 220, 220, 220), ("K1", 220, 220, 250)]
    static func cabe(_ m: MallaLista, _ i: Int) -> Bool {
        let p = lista[i]; return max(m.ancho, m.fondo) <= max(p.x, p.y) && min(m.ancho, m.fondo) <= min(p.x, p.y) && m.alto <= p.z
    }
    static func entra(_ m: MallaLista) -> Bool { lista.indices.contains { cabe(m, $0) } }
    static func texto(_ m: MallaLista) -> String {
        let si = lista.indices.filter { cabe(m, $0) }.map { lista[$0].nombre }
        return si.isEmpty ? "No entra en la AD5X ni en la K1: achicalo o cortalo en el slicer" : "Entra en la " + si.joined(separator: " y la ")
    }
}

struct AjustesObjeto: View {
    @Binding var objeto: Objeto
    let malla: MallaLista
    @Environment(\.dismiss) private var cerrar
    @State private var eje = 2
    @State private var real = ""
    @State private var mensaje: String?

    init(objeto: Binding<Objeto>, malla: MallaLista) { _objeto = objeto; self.malla = malla }

    private var medidas: [Float] { [malla.ancho, malla.fondo, malla.alto] }

    var body: some View {
        NavigationStack {
            Form {
                Section("Nombre") { TextField("Nombre", text: $objeto.nombre) }
                Section {
                    Picker("Qué mediste", selection: $eje) {
                        ForEach(0..<3) { i in Text(String(format: "%@: %.1f mm", ["Ancho", "Fondo", "Alto"][i], medidas[i])).tag(i) }
                    }
                    TextField("Medida real en mm (ej. 48,3)", text: $real).keyboardType(.decimalPad)
                    Button("Ajustar tamaño", action: ajustar).disabled(real.isEmpty)
                    if let mensaje { Text(mensaje).font(.footnote).foregroundStyle(.secondary) }
                    if objeto.opciones.escala != 1 { Button("Volver al tamaño original") { objeto.opciones.escala = 1; mensaje = nil } }
                } header: { Text("Tamaño real") } footer: { Text("Medí con calibre el lado más largo. Si mediste el alto con la base recortada, sumale el recorte. También sirve para agrandar o achicar.") }
                Section {
                    Stepper(value: $objeto.opciones.corte, in: 0...20, step: 0.2) { Text(String(format: "Recorte de base: %.1f mm", objeto.opciones.corte)) }
                    HStack {
                        Text("Girar"); Spacer()
                        Button("Adelante") { girar(0) }
                        Button("Costado") { girar(1) }
                    }.buttonStyle(.bordered)
                } header: { Text("Apoyo en la cama") } footer: { Text("El recorte deja la base bien plana para que pegue.") }
                Section {
                    Picker("Suavizado", selection: $objeto.opciones.suavizado) { Text("Nada").tag(0); Text("Poco").tag(1); Text("Medio").tag(2); Text("Mucho").tag(3) }.pickerStyle(.segmented)
                    Toggle("Más detalle (tarda más)", isOn: $objeto.opciones.fina)
                    Toggle("Macizo por dentro", isOn: $objeto.opciones.rellenar)
                } header: { Text("Superficie") } footer: { Text("El suavizado saca el granulado del escaneo, pero redondea los bordes finos.") }
            }
            .navigationTitle("Ajustes").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { cerrar() } }
        }.presentationDetents([.medium, .large])
    }

    /// El motor gira siempre en orden X, Y, Z: se busca la combinación que equivale a girar lo que se ve.
    private func girar(_ eje: Int) {
        func matriz(_ x: Int, _ y: Int, _ z: Int) -> [[Int]] {
            var f = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
            for _ in 0..<x { f = [f[0], f[2].map { -$0 }, f[1]] }
            for _ in 0..<y { f = [f[2], f[1], f[0].map { -$0 }] }
            for _ in 0..<z { f = [f[1].map { -$0 }, f[0], f[2]] }
            return f
        }
        let f = matriz(objeto.opciones.giroX, objeto.opciones.giroY, objeto.opciones.giroZ)
        let meta = eje == 0 ? [f[0], f[2].map { -$0 }, f[1]] : [f[2], f[1], f[0].map { -$0 }]
        for x in 0..<4 { for y in 0..<4 { for z in 0..<4 where matriz(x, y, z) == meta {
            objeto.opciones.giroX = x; objeto.opciones.giroY = y; objeto.opciones.giroZ = z; return
        } } }
    }

    private func ajustar() {
        let m = medidas[eje]
        guard let v = Float(real.replacingOccurrences(of: ",", with: ".")), v > 0, m > 0 else { mensaje = "Escribí la medida en milímetros."; return }
        let k = v / m
        guard k > 0.01, k < 100 else { mensaje = "Esa medida no parece correcta."; return }
        objeto.opciones.escala *= k
        mensaje = String(format: "Listo: se corrigió %+.1f %%.", (k - 1) * 100) + (abs(k - 1) > 0.15 ? " Es mucho: revisá que hayas elegido el lado correcto." : "")
        real = ""
    }
}

/// Vista 3D de la malla reparada sobre una cama de 220 × 220 mm.
struct VisorMalla: UIViewRepresentable {
    let malla: MallaLista?
    final class Estado { weak var malla: MallaLista?; var nodo: SCNNode? }
    func makeCoordinator() -> Estado { Estado() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(); v.scene = SCNScene(); v.allowsCameraControl = true; v.autoenablesDefaultLighting = true
        v.antialiasingMode = .multisampling4X; v.backgroundColor = .secondarySystemBackground
        let cama = SCNNode(geometry: SCNPlane(width: 220, height: 220))
        cama.geometry?.firstMaterial?.diffuse.contents = UIColor.systemBlue.withAlphaComponent(0.18)
        cama.geometry?.firstMaterial?.isDoubleSided = true
        cama.eulerAngles.x = -.pi / 2; cama.position.y = -0.2
        v.scene?.rootNode.addChildNode(cama)
        let camara = SCNNode(); camara.camera = SCNCamera(); camara.camera?.zNear = 1; camara.camera?.zFar = 5000; camara.name = "camara"
        v.scene?.rootNode.addChildNode(camara); v.pointOfView = camara
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let e = context.coordinator
        guard let malla, e.malla !== malla, let pos = malla.c.pos, let idx = malla.c.idx else { return }
        let primera = e.nodo == nil
        e.malla = malla; e.nodo?.removeFromParentNode()
        let n = Int(malla.c.vertices), t = Int(malla.c.triangulos)
        var normales = [Float](repeating: 0, count: n * 3)
        var copia = malla.c
        malla_normales(&copia, &normales)
        func fuente(_ d: Data, _ s: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: d, semantic: s, vectorCount: n, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        }
        let g = SCNGeometry(sources: [fuente(Data(bytes: pos, count: n * 12), .vertex), fuente(normales.withUnsafeBytes { Data($0) }, .normal)],
                            elements: [SCNGeometryElement(data: Data(bytes: idx, count: t * 12), primitiveType: .triangles, primitiveCount: t, bytesPerIndex: 4)])
        g.firstMaterial?.diffuse.contents = UIColor.systemOrange
        g.firstMaterial?.lightingModel = .blinn
        let nodo = SCNNode(geometry: g); nodo.eulerAngles.x = -.pi / 2 // z de impresión hacia arriba
        v.scene?.rootNode.addChildNode(nodo); e.nodo = nodo
        if primera, let c = v.scene?.rootNode.childNode(withName: "camara", recursively: false) {
            let r = max(malla.ancho, malla.fondo, malla.alto)
            c.position = SCNVector3(r * 1.1, malla.alto / 2 + r * 0.9, r * 1.7)
            c.look(at: SCNVector3(0, malla.alto / 2, 0))
            v.defaultCameraController.target = SCNVector3(0, malla.alto / 2, 0)
        }
    }
}

struct VisorOriginal: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(); v.scene = try? SCNScene(url: url); v.allowsCameraControl = true; v.autoenablesDefaultLighting = true
        v.backgroundColor = .secondarySystemBackground; return v
    }
    func updateUIView(_ v: SCNView, context: Context) {}
}

struct Preparacion: View {
    let empezar: (Bool) -> Void
    @State private var deMas = false
    @Environment(\.dismiss) private var cerrar
    init(empezar: @escaping (Bool) -> Void) { self.empezar = empezar }

    var body: some View {
        NavigationStack {
            List {
                Section("Antes de empezar") {
                    fila("lightbulb", .yellow, "Luz pareja y suave", "Sin sol directo ni flash. Las sombras fuertes se copian al modelo.")
                    fila("table.furniture", .brown, "Apoyalo donde puedas dar toda la vuelta", "Sobre diario o una tela con dibujo: ayuda a ubicar la cámara.")
                    fila("sparkles", .blue, "Si brilla, es transparente o muy liso", "Opacalo con talco o spray para pies, o pegale pedacitos de cinta de papel.")
                    fila("ruler", .orange, "Medí un lado con calibre", "Después lo cargás en Ajustes para que salga del tamaño exacto.")
                }
                Section("Qué sale bien") {
                    fila("checkmark.circle", .green, "Objetos de más de 8 cm, opacos y con textura", "Figuras, carcasas, piedras, juguetes.")
                    fila("xmark.circle", .red, "Roscas, encastres y piezas muy chicas", "Esas conviene medirlas y dibujarlas en CAD.")
                }
                Section { Toggle("Sacar fotos de más para la PC", isOn: $deMas) } footer: { Text("Para reconstruirlo con más detalle en la computadora. Ocupa más espacio.") }
            }
            .navigationTitle("Escanear objeto").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { cerrar() } } }
            .safeAreaInset(edge: .bottom) {
                Button { cerrar(); empezar(deMas) } label: { Text("Empezar").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }
                    .buttonStyle(.borderedProminent).padding().background(.bar)
            }
        }
    }
    private func fila(_ i: String, _ c: Color, _ t: String, _ d: String) -> some View {
        Label { VStack(alignment: .leading) { Text(t).font(.headline); Text(d).font(.subheadline).foregroundStyle(.secondary) } } icon: { Image(systemName: i).foregroundStyle(c) }
    }
}
