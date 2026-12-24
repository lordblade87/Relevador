import SwiftUI

struct Capa: Identifiable { let id: String; let nombre: String; let color: Color }
let capas: [Capa] = [
    Capa(id: "MUROS", nombre: "Muros", color: .primary), Capa(id: "PUERTAS", nombre: "Puertas", color: .red),
    Capa(id: "VENTANAS", nombre: "Ventanas", color: .blue), Capa(id: "VANOS", nombre: "Vanos", color: .purple),
    Capa(id: "MOBILIARIO", nombre: "Muebles", color: .orange), Capa(id: "COTAS", nombre: "Cotas", color: .green),
    Capa(id: "TEXTOS", nombre: "Textos", color: .brown)
]

struct PlanoView: View {
    @EnvironmentObject var biblioteca: Biblioteca
    @State private var escaneo: Escaneo
    private let guardable: Bool
    @State private var planta: Planta?
    @State private var falla: String?
    @State private var ajustes = false
    @State private var archivo: Archivo?

    init(escaneo: Escaneo, guardable: Bool = true) {
        _escaneo = State(initialValue: escaneo)
        self.guardable = guardable
    }

    var body: some View {
        VStack(spacing: 0) {
            if let planta {
                Dibujo(planta: planta, ocultas: Set(escaneo.opciones.ocultas))
                ForEach(planta.avisos, id: \.self) { a in
                    Label(a, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.vertical, 3)
                }
                HStack {
                    Text(planta.area.map { String(format: "%.2f m²", $0) } ?? "Sin superficie").font(.headline)
                    Spacer()
                    Text(String(format: "Altura %.2f m", planta.altura)).foregroundStyle(.secondary)
                }.padding(.horizontal).padding(.top, 8)
                leyenda
            } else if let falla {
                ContentUnavailableView("No se pudo armar el plano", systemImage: "xmark.octagon", description: Text(falla))
            } else { ProgressView().frame(maxHeight: .infinity) }
        }
        .navigationTitle(escaneo.nombre).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { ajustes = true } label: { Label("Ajustes", systemImage: "slider.horizontal.3") }
            Menu {
                Button("Plano DXF (AutoCAD, Revit, LightBurn)", systemImage: "square.and.pencil") { exportarDXF() }
                if FileManager.default.fileExists(atPath: biblioteca.modelo(escaneo).path) {
                    Button("Modelo 3D (USDZ)", systemImage: "cube") { archivo = Archivo(url: biblioteca.modelo(escaneo)) }
                }
                if guardable {
                    Button("Datos para revisar errores", systemImage: "ladybug") { archivo = Archivo(url: biblioteca.json(escaneo)) }
                }
            } label: { Label("Exportar", systemImage: "square.and.arrow.up") }
        }
        .sheet(isPresented: $ajustes) {
            if let planta { AjustesView(escaneo: $escaneo, planta: planta) }
        }
        .sheet(item: $archivo) { Compartir(url: $0.url) }
        .alert("Error", isPresented: Binding(get: { falla != nil && planta != nil }, set: { if !$0 { falla = nil } })) {
            Button("OK") {}
        } message: { Text(falla ?? "") }
        .onAppear(perform: recalcular)
        .onChange(of: escaneo.opciones) { recalcular(); guardar() }
        .onChange(of: escaneo.nombre) { guardar() }
    }

    private var leyenda: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(capas) { c in
                    let oculta = escaneo.opciones.ocultas.contains(c.id)
                    Button {
                        if oculta { escaneo.opciones.ocultas.removeAll { $0 == c.id } } else { escaneo.opciones.ocultas.append(c.id) }
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(c.color).frame(width: 11, height: 11)
                            Text(c.nombre).font(.subheadline).strikethrough(oculta)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color(.secondarySystemBackground), in: Capsule()).opacity(oculta ? 0.4 : 1)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal).padding(.vertical, 10)
        }
    }

    private func guardar() { if guardable { biblioteca.guardar(escaneo) } }

    private func recalcular() {
        do { planta = try Motor.uno.planta(escaneo) } catch { falla = error.localizedDescription }
    }

    private func exportarDXF() {
        do {
            let prohibidos = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines)
            let limpio = escaneo.nombre.components(separatedBy: prohibidos).joined(separator: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent((limpio.isEmpty ? "Plano" : limpio) + " (\(escaneo.opciones.unidad)).dxf")
            try Motor.uno.dxf(escaneo).write(to: url, options: .atomic)
            archivo = Archivo(url: url)
        } catch { falla = error.localizedDescription }
    }
}

struct Archivo: Identifiable { let url: URL; var id: String { url.path } }

struct Compartir: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

/// Dibuja las mismas entidades que van al DXF. Pellizcar: zoom. Arrastrar: mover. Doble toque: encuadrar.
struct Dibujo: View {
    let planta: Planta
    let ocultas: Set<String>
    @State private var zoom: CGFloat = 1
    @State private var mover: CGSize = .zero
    @GestureState private var pellizco: CGFloat = 1
    @GestureState private var arrastre: CGSize = .zero

    init(planta: Planta, ocultas: Set<String>) { self.planta = planta; self.ocultas = ocultas }

    var body: some View {
        Canvas { ctx, tam in
            let (x0, y0, x1, y1) = limites()
            let e = min(tam.width / CGFloat(max(x1 - x0, 0.5)), tam.height / CGFloat(max(y1 - y0, 0.5))) * 0.92 * zoom * pellizco
            let ox = tam.width / 2 + mover.width + arrastre.width, oy = tam.height / 2 + mover.height + arrastre.height
            func P(_ p: [Double]) -> CGPoint {
                CGPoint(x: ox + CGFloat(p[0] - (x0 + x1) / 2) * e, y: oy - CGFloat(p[1] - (y0 + y1) / 2) * e)
            }
            for en in planta.entidades where !ocultas.contains(en.capa) {
                let color = capas.first { $0.id == en.capa }?.color ?? .primary
                var camino = Path()
                switch en.t {
                case "l":
                    guard let a = en.a, let b = en.b else { continue }
                    camino.move(to: P(a)); camino.addLine(to: P(b))
                case "p":
                    guard let pts = en.pts else { continue }
                    camino.addLines(pts.map(P)); camino.closeSubpath()
                    if en.capa == "MUROS" { ctx.fill(camino, with: .color(color.opacity(0.75))) }
                case "a":
                    guard let c = en.c, let r = en.r, let a1 = en.a1, var a2 = en.a2 else { continue }
                    if a2 < a1 { a2 += 360 }
                    camino.addLines((0...24).map { i in
                        let g = (a1 + (a2 - a1) * Double(i) / 24) * .pi / 180
                        return P([c[0] + r * cos(g), c[1] + r * sin(g)])
                    })
                case "x":
                    guard let p = en.p, let s = en.s, let h = en.h else { continue }
                    var copia = ctx
                    let q = P(p)
                    copia.translateBy(x: q.x, y: q.y)
                    copia.rotate(by: .degrees(-(en.ang ?? 0)))
                    copia.draw(Text(s).font(.system(size: max(2, CGFloat(h) * e * 1.35))).foregroundStyle(color),
                               at: .zero, anchor: en.izq == true ? .bottomLeading : .center)
                    continue
                default: continue
                }
                ctx.stroke(camino, with: .color(color), style: StrokeStyle(lineWidth: 1.2, dash: en.capa == "VANOS" ? [6, 4] : []))
            }
        }
        .background(Color(.systemBackground))
        .contentShape(Rectangle())
        .gesture(DragGesture().updating($arrastre) { v, s, _ in s = v.translation }
            .onEnded { mover.width += $0.translation.width; mover.height += $0.translation.height }
            .simultaneously(with: MagnificationGesture().updating($pellizco) { v, s, _ in s = v }
                .onEnded { zoom = min(max(zoom * $0, 0.5), 20) }))
        .onTapGesture(count: 2) { withAnimation { zoom = 1; mover = .zero } }
        .clipped()
    }

    private func limites() -> (Double, Double, Double, Double) {
        let pts = planta.entidades.flatMap { e in (e.pts ?? []) + [e.a, e.b, e.c, e.p].compactMap { $0 } }
        let xs = pts.map { $0[0] }, ys = pts.map { $0[1] }
        return (xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 1, ys.max() ?? 1)
    }
}

struct AjustesView: View {
    @Binding var escaneo: Escaneo
    let planta: Planta
    @Environment(\.dismiss) private var cerrar
    @State private var muro = ""
    @State private var real = ""
    @State private var mensaje: String?

    init(escaneo: Binding<Escaneo>, planta: Planta) { _escaneo = escaneo; self.planta = planta }

    var body: some View {
        NavigationStack {
            Form {
                Section("Nombre") { TextField("Nombre", text: $escaneo.nombre) }
                Section {
                    Picker("Muro que mediste", selection: $muro) {
                        Text("Elegir").tag("")
                        ForEach(planta.medidas) { m in Text(String(format: "%@: %.2f m", m.nombre, m.largo)).tag(m.id) }
                    }
                    TextField("Medida real en metros (ej. 4,85)", text: $real).keyboardType(.decimalPad)
                    Button("Ajustar todo el plano", action: ajustar).disabled(muro.isEmpty || real.isEmpty)
                    if let mensaje { Text(mensaje).font(.footnote).foregroundStyle(.secondary) }
                    if escaneo.opciones.escala != 1 { Button("Volver a la medida del sensor") { escaneo.opciones.escala = 1; mensaje = nil } }
                } header: { Text("Ajustar con cinta") } footer: { Text("Medí por adentro, de esquina a esquina. Conviene usar el muro más largo.") }
                Section {
                    Stepper(value: $escaneo.opciones.espesor, in: 0.05...0.60, step: 0.01) {
                        Text(String(format: "Espesor de muros: %.2f m", escaneo.opciones.espesor))
                    }
                } footer: { Text("El LiDAR ve solo la cara interior. El espesor lo ponés vos.") }
                Section("Unidad del DXF") {
                    Picker("Unidad", selection: $escaneo.opciones.unidad) {
                        Text("Metros").tag("m"); Text("Centímetros").tag("cm"); Text("Milímetros").tag("mm")
                    }.pickerStyle(.segmented)
                }
                let puertas = planta.aberturas.filter { $0.capa == "PUERTAS" }
                if !puertas.isEmpty {
                    Section {
                        ForEach(puertas) { p in
                            HStack {
                                Text(p.detalle)
                                Spacer()
                                Button("Girar") { escaneo.opciones.puertas[p.id] = ((escaneo.opciones.puertas[p.id] ?? 0) + 1) % 4 }
                            }
                        }
                    } header: { Text("Sentido de las puertas") } footer: { Text("El sensor no sabe para qué lado abren. Tocá Girar hasta que quede bien.") }
                }
            }
            .navigationTitle("Ajustes").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { cerrar() } }
        }.presentationDetents([.medium, .large])
    }

    private func ajustar() {
        guard let m = planta.medidas.first(where: { $0.id == muro }), m.largo > 0,
              let v = Double(real.replacingOccurrences(of: ",", with: ".")), v > 0 else { mensaje = "Escribí la medida en metros."; return }
        let k = v / m.largo
        guard k > 0.8, k < 1.25 else {
            mensaje = String(format: "Hay demasiada diferencia (%.0f%%). Revisá el muro y que esté en metros.", (k - 1) * 100); return
        }
        escaneo.opciones.escala *= k
        mensaje = String(format: "Listo: el plano se corrigió %+.1f%%.", (k - 1) * 100)
        real = ""
    }
}
