import SwiftUI

@main
struct RelevadorApp: App {
    @StateObject private var biblioteca = Biblioteca()
    @StateObject private var objetos = BibliotecaObjetos()
    var body: some Scene {
        WindowGroup { Inicio().environmentObject(biblioteca).environmentObject(objetos) }
    }
}

struct Inicio: View {
    @EnvironmentObject private var biblioteca: Biblioteca
    @EnvironmentObject private var objetos: BibliotecaObjetos
    @State private var habitacion = false
    @State private var preparar = false
    @State private var pedido: Pedido?
    @State private var enCurso: Pedido?
    @State private var importar = false
    @State private var aviso: String?
    @State private var camino: [Destino] = Inicio.inicial

    enum Destino: Hashable { case ejemploPlano, ejemploObjeto, plano(UUID), objeto(UUID) }
    struct Pedido: Identifiable { let id = UUID(); let deMas: Bool }

    private static var inicial: [Destino] {
        let a = ProcessInfo.processInfo.arguments
        return a.contains("-demoObjeto") ? [.ejemploObjeto] : a.contains("-demo") ? [.ejemploPlano] : []
    }

    private var puede: (objeto: Bool, habitacion: Bool) {
        #if targetEnvironment(simulator)
        return (false, false)
        #else
        return (FlujoObjeto.disponible, PantallaCaptura.disponible)
        #endif
    }

    var body: some View {
        NavigationStack(path: $camino) {
            List {
                Section {
                    boton("Escanear objeto", "Para reimprimirlo en 3D", "cube.fill", .orange) { preparar = true }.disabled(!puede.objeto)
                    boton("Escanear habitación", "Plano en DXF para AutoCAD", "square.split.bottomrightquarter.fill", .blue) { habitacion = true }.disabled(!puede.habitacion)
                    boton("Reparar un archivo 3D", "STL, OBJ, PLY o USDZ", "wrench.and.screwdriver.fill", .green) { importar = true }
                } footer: { if !puede.objeto { Text("Este dispositivo no tiene LiDAR: podés ver y reparar modelos, pero no escanear.") } }
                Section("Mis objetos") {
                    ForEach(objetos.objetos) { o in
                        NavigationLink(value: Destino.objeto(o.id)) { renglon(o.nombre, o.fecha, o.archivo == nil ? "Falta armar el modelo" : nil) }
                            .swipeActions { Button("Borrar", role: .destructive) { objetos.borrar(o) } }
                    }
                    NavigationLink("Ver un ejemplo", value: Destino.ejemploObjeto).foregroundStyle(.secondary)
                }
                Section("Mis planos") {
                    ForEach(biblioteca.escaneos) { e in
                        NavigationLink(value: Destino.plano(e.id)) { renglon(e.nombre, e.fecha, nil) }
                            .swipeActions { Button("Borrar", role: .destructive) { biblioteca.borrar(e) } }
                    }
                    NavigationLink("Ver un ejemplo", value: Destino.ejemploPlano).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Relevador")
            .navigationDestination(for: Destino.self) { d in
                switch d {
                case .ejemploPlano: if let e = Biblioteca.ejemplo() { PlanoView(escaneo: e, guardable: false) }
                case .ejemploObjeto: ObjetoView(objeto: .ejemplo, guardable: false)
                case .plano(let id): if let e = biblioteca.escaneos.first(where: { $0.id == id }) { PlanoView(escaneo: e) }
                case .objeto(let id): if let o = objetos.objetos.first(where: { $0.id == id }) { ObjetoView(objeto: o) }
                }
            }
            .sheet(isPresented: $preparar, onDismiss: { enCurso = pedido; pedido = nil }) { Preparacion { pedido = Pedido(deMas: $0) } }
            .fileImporter(isPresented: $importar, allowedContentTypes: MallaCruda.tipos) { r in
                switch r {
                case .success(let u): if let o = objetos.importar(u) { camino = [.objeto(o.id)] }
                case .failure(let e): aviso = e.localizedDescription
                }
            }
            .alert("Aviso", isPresented: Binding(get: { mensaje != nil }, set: { if !$0 { aviso = nil; biblioteca.falla = nil; objetos.falla = nil } })) {
                Button("OK") {}
            } message: { Text(mensaje ?? "") }
            #if !targetEnvironment(simulator)
            .fullScreenCover(isPresented: $habitacion) { PantallaCaptura { datos, h in guardarHabitacion(datos) { try h.export(to: $0, exportOptions: .parametric) } } }
            .fullScreenCover(item: $enCurso) { p in
                PantallaObjeto(modo: .escanear(deMas: p.deMas), fotos: objetos.fotos(p.id),
                               modelo: objetos.carpeta(p.id).appendingPathComponent("Original.usdz"), id: p.id) { r in guardarObjeto(p.id, r) }
            }
            #endif
        }
    }

    private var mensaje: String? { aviso ?? biblioteca.falla ?? objetos.falla }

    private func guardarHabitacion(_ datos: Datos, modelo: (URL) throws -> Void) {
        let e = Escaneo(nombre: "Habitación \(biblioteca.escaneos.count + 1)", datos: datos)
        biblioteca.guardar(e)
        // El plano ya quedó guardado; si falla el modelo 3D solo se avisa.
        do { try modelo(biblioteca.modelo(e)) } catch { aviso = "El plano se guardó, pero no se pudo crear el modelo 3D." }
        camino = [.plano(e.id)]
    }

    #if !targetEnvironment(simulator)
    private func guardarObjeto(_ id: UUID, _ r: PantallaObjeto.Resultado) {
        enCurso = nil
        var o = Objeto(id: id, nombre: "Objeto \(objetos.objetos.count + 1)")
        switch r {
        case .cancelado: objetos.borrar(o); return
        case .soloFotos: break
        case .listo(let volteado, let incompleto):
            o.archivo = "Original.usdz"
            o.opciones.corte = volteado ? 0.4 : 0.8
            if incompleto { aviso = avisoIncompleto }
        }
        objetos.guardar(o)
        camino = [.objeto(id)]
    }
    #endif

    private func boton(_ t: String, _ d: String, _ i: String, _ c: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            HStack(spacing: 14) {
                Image(systemName: i).font(.title2).foregroundStyle(.white).frame(width: 48, height: 48).background(c, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading) { Text(t).font(.headline).foregroundStyle(Color.primary); Text(d).font(.subheadline).foregroundStyle(.secondary) }
            }.padding(.vertical, 4)
        }
    }

    private func renglon(_ t: String, _ f: Date, _ extra: String?) -> some View {
        VStack(alignment: .leading) {
            Text(t)
            Text(f.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            if let extra { Text(extra).font(.caption).foregroundStyle(.orange) }
        }
    }
}
