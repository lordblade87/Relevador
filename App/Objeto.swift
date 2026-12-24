import Foundation
import ImageIO
import ModelIO
import UniformTypeIdentifiers
import simd

struct OpcionesObjeto: Codable, Equatable {
    var escala: Float = 1
    var corte: Float = 0.8
    var suavizado = 1
    var fina = false
    var rellenar = true
    var giroX = 0, giroY = 0, giroZ = 0
}

struct Objeto: Codable, Identifiable {
    var id = UUID()
    var nombre: String
    var fecha = Date()
    var opciones = OpcionesObjeto()
    var archivo: String? // nombre del modelo original dentro de la carpeta
    var importado = false
}

/// Guarda cada objeto en Archivos > En mi iPhone > Relevador > Objetos.
final class BibliotecaObjetos: ObservableObject {
    @Published var objetos: [Objeto] = []
    @Published var falla: String?
    private let raiz = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Objetos", isDirectory: true)
    private var fm: FileManager { .default }

    init() {
        let carpetas = (try? fm.contentsOfDirectory(at: raiz, includingPropertiesForKeys: nil)) ?? []
        objetos = carpetas.compactMap { c in
            guard let d = try? Data(contentsOf: c.appendingPathComponent("datos.json")) else { return nil }
            return try? JSONDecoder().decode(Objeto.self, from: d)
        }.sorted { $0.fecha > $1.fecha }
    }

    func carpeta(_ id: UUID) -> URL { raiz.appendingPathComponent(id.uuidString, isDirectory: true) }
    func fotos(_ id: UUID) -> URL { carpeta(id).appendingPathComponent("Fotos", isDirectory: true) }
    func modelo(_ o: Objeto) -> URL? {
        if o.nombre == Objeto.ejemplo.nombre, o.id == Objeto.ejemplo.id { return Bundle.main.url(forResource: "ejemplo_objeto", withExtension: "stl") }
        return o.archivo.map { carpeta(o.id).appendingPathComponent($0) }
    }
    func cantidadFotos(_ id: UUID) -> Int { ((try? fm.contentsOfDirectory(atPath: fotos(id).path)) ?? []).filter { !$0.hasPrefix(".") }.count }

    func guardar(_ o: Objeto) {
        do {
            try fm.createDirectory(at: carpeta(o.id), withIntermediateDirectories: true)
            try JSONEncoder().encode(o).write(to: carpeta(o.id).appendingPathComponent("datos.json"), options: .atomic)
            if let i = objetos.firstIndex(where: { $0.id == o.id }) { objetos[i] = o } else { objetos.insert(o, at: 0) }
        } catch { falla = "No se pudo guardar: \(error.localizedDescription)" }
    }

    func borrar(_ o: Objeto) {
        do {
            if fm.fileExists(atPath: carpeta(o.id).path) { try fm.removeItem(at: carpeta(o.id)) }
            objetos.removeAll { $0.id == o.id }
        } catch { falla = "No se pudo borrar: \(error.localizedDescription)" }
    }

    func borrarFotos(_ o: Objeto) {
        do { try fm.removeItem(at: fotos(o.id)); objectWillChange.send() } catch { falla = "No se pudieron borrar las fotos: \(error.localizedDescription)" }
    }

    /// Copia un modelo elegido en Archivos. Devuelve nil si falla.
    func importar(_ url: URL) -> Objeto? {
        let permiso = url.startAccessingSecurityScopedResource()
        defer { if permiso { url.stopAccessingSecurityScopedResource() } }
        var o = Objeto(nombre: url.deletingPathExtension().lastPathComponent)
        o.archivo = "Original." + url.pathExtension.lowercased(); o.importado = true
        o.opciones.corte = 0; o.opciones.suavizado = 0
        do {
            try fm.createDirectory(at: carpeta(o.id), withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: carpeta(o.id).appendingPathComponent(o.archivo!))
            guardar(o); return o
        } catch { falla = "No se pudo abrir el archivo: \(error.localizedDescription)"; return nil }
    }
}

extension Objeto {
    static let ejemplo = Objeto(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, nombre: "Perilla de ejemplo", archivo: "ejemplo")
}

/// Triángulos leídos de un archivo 3D, todavía sin reparar.
struct MallaCruda: @unchecked Sendable {
    var pos: [Float] = []
    var idx: [UInt32] = []
    var yArriba = true
    var aMilimetros: Float = 1000

    static let tipos: [UTType] = [UTType.usdz] + ["stl", "obj", "ply"].compactMap { UTType(filenameExtension: $0) }

    static func leer(_ url: URL) throws -> MallaCruda {
        let asset = MDLAsset(url: url)
        var m = MallaCruda()
        for malla in (asset.childObjects(of: MDLMesh.self) as? [MDLMesh]) ?? [] {
            guard let d = malla.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else { continue }
            let base = UInt32(m.pos.count / 3), n = malla.vertexCount, t = MDLTransform.globalTransform(with: malla, atTime: 0)
            m.pos.reserveCapacity(m.pos.count + n * 3)
            for i in 0..<n {
                let f = d.dataStart.advanced(by: i * d.stride).assumingMemoryBound(to: Float.self)
                let p = t * simd_float4(f[0], f[1], f[2], 1)
                m.pos.append(p.x); m.pos.append(p.y); m.pos.append(p.z)
            }
            for parte in (malla.submeshes as? [MDLSubmesh]) ?? [] {
                let mapa = parte.indexBuffer(asIndexType: .uInt32).map(), c = parte.indexCount
                let q = mapa.bytes.assumingMemoryBound(to: UInt32.self)
                func cara(_ a: Int, _ b: Int, _ c: Int) { m.idx.append(base + q[a]); m.idx.append(base + q[b]); m.idx.append(base + q[c]) }
                switch parte.geometryType {
                case .triangles: for i in stride(from: 0, to: c - 2, by: 3) { cara(i, i + 1, i + 2) }
                case .quads: for i in stride(from: 0, to: c - 3, by: 4) { cara(i, i + 1, i + 2); cara(i, i + 2, i + 3) }
                default: continue
                }
            }
        }
        guard !m.idx.isEmpty else { throw Falla(texto: "El archivo no tiene una malla de triángulos que se pueda usar.") }
        // Unidades: el escaneo viene en metros; un STL, casi siempre en milímetros.
        var lo = simd_float3(repeating: .greatestFiniteMagnitude), hi = -lo
        for i in stride(from: 0, to: m.pos.count, by: 3) { let p = simd_float3(m.pos[i], m.pos[i + 1], m.pos[i + 2]); lo = simd_min(lo, p); hi = simd_max(hi, p) }
        let mayor = (hi - lo).max(), ext = url.pathExtension.lowercased()
        if ext == "stl" { m.yArriba = false; m.aMilimetros = mayor < 1 ? 1000 : 1 }
        else if ext == "usdz" { m.yArriba = asset.upAxis.z < 0.5; m.aMilimetros = mayor < 5 ? 1000 : 10 }
        else { m.aMilimetros = mayor < 5 ? 1000 : 1 }
        return m
    }
}

/// Malla reparada por el motor en C++. Libera la memoria sola.
final class MallaLista: @unchecked Sendable {
    private(set) var c: ResMalla
    private init(_ c: ResMalla) { self.c = c }
    deinit { malla_liberar(&c) }

    var ancho: Float { c.dim.0 }
    var fondo: Float { c.dim.1 }
    var alto: Float { c.dim.2 }

    static func preparar(_ m: MallaCruda, _ o: OpcionesObjeto) throws -> MallaLista {
        var op = OpMalla()
        op.escala = m.aMilimetros * o.escala
        op.yArriba = m.yArriba ? 1 : 0
        op.giroX = Int32(o.giroX); op.giroY = Int32(o.giroY); op.giroZ = Int32(o.giroZ)
        op.corte = o.corte; op.suavizado = Int32(o.suavizado)
        op.celdas = o.fina ? 400 : 256
        op.rellenar = o.rellenar ? 1 : 0
        var r = ResMalla()
        switch malla_preparar(m.pos, Int32(m.pos.count / 3), m.idx, Int32(m.idx.count / 3), &op, &r) {
        case 0: return MallaLista(r)
        case 2: throw Falla(texto: "No quedó ningún volumen para imprimir. Probá con menos recorte de base.")
        case 3: throw Falla(texto: "No alcanzó la memoria. Probá con calidad normal.")
        default: throw Falla(texto: "La malla está vacía o dañada.")
        }
    }

    func escribirSTL(_ url: URL) throws {
        if malla_escribir_stl(&c, url.path) != 0 { throw Falla(texto: "No se pudo escribir el STL. Revisá el espacio libre.") }
    }
}

/// Fotos en JPG dentro de un zip, para reconstruir con más detalle en la PC.
func zipDeFotos(_ carpeta: URL, nombre: String) throws -> URL {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let jpg = tmp.appendingPathComponent(nombre + " - fotos", isDirectory: true)
    try fm.createDirectory(at: jpg, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: jpg) }
    var n = 0
    for f in try fm.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: nil).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        autoreleasepool {
            let salida = jpg.appendingPathComponent(f.deletingPathExtension().lastPathComponent + ".jpg")
            guard let src = CGImageSourceCreateWithURL(f as CFURL, nil), CGImageSourceGetCount(src) > 0,
                  let dst = CGImageDestinationCreateWithURL(salida as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImageFromSource(dst, src, CGImageSourceGetPrimaryImageIndex(src), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
            if CGImageDestinationFinalize(dst) { n += 1 }
        }
    }
    guard n > 0 else { throw Falla(texto: "No se pudieron leer las fotos.") }
    let zip = tmp.appendingPathComponent(nombre + " - fotos.zip")
    var e1: NSError?, e2: Error?
    NSFileCoordinator().coordinate(readingItemAt: jpg, options: .forUploading, error: &e1) { u in
        do { try fm.copyItem(at: u, to: zip) } catch { e2 = error }
    }
    if let e = e1 ?? e2 { throw e }
    return zip
}

func nombreLimpio(_ s: String, siVacio: String) -> String {
    let malos = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines)
    let r = s.components(separatedBy: malos).joined(separator: "-").trimmingCharacters(in: .whitespaces)
    return r.isEmpty ? siVacio : r
}
