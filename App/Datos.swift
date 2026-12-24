import Foundation
import JavaScriptCore

/// Lo que se guarda de cada escaneo, en metros y ya en planta (x, y).
struct Datos: Codable {
    struct Muro: Codable { var id: String; var x, y, ux, uy, ancho, alto: Double }
    struct Abertura: Codable { var id: String; var x, y, ux, uy, ancho, alto, base: Double; var muro: String? }
    struct Mueble: Codable { var x, y, ux, uy, ancho, fondo: Double; var nombre: String }
    var muros: [Muro] = []
    var puertas: [Abertura] = []
    var ventanas: [Abertura] = []
    var vanos: [Abertura] = []
    var muebles: [Mueble] = []
    var curvos = false
    var areaPiso = 0.0
}

struct Opciones: Codable, Equatable {
    var espesor = 0.15
    var escala = 1.0
    var unidad = "m"
    var puertas: [String: Int] = [:]
    var ocultas: [String] = []
}

struct Escaneo: Codable, Identifiable {
    var id = UUID()
    var nombre: String
    var fecha = Date()
    var datos: Datos
    var opciones = Opciones()
}

/// Resultado del motor, listo para dibujar.
struct Planta: Decodable {
    struct Entidad: Decodable {
        var t: String
        var capa: String
        var a, b, c, p: [Double]?
        var pts: [[Double]]?
        var r, a1, a2, h, ang: Double?
        var s: String?
        var izq: Bool?
    }
    struct Medida: Decodable, Identifiable { var id, nombre: String; var largo, alto: Double }
    struct Abertura: Decodable, Identifiable { var id, capa, cod, detalle: String }
    var entidades: [Entidad]
    var medidas: [Medida]
    var aberturas: [Abertura]
    var avisos: [String]
    var area: Double?
    var altura: Double
}

/// Puente con motor.js: el mismo código dibuja en pantalla y escribe el DXF.
final class Motor {
    static let uno = Motor()
    private let contexto = JSContext()!
    private var error: String?

    private init() {
        contexto.exceptionHandler = { [weak self] _, e in self?.error = e?.toString() }
        if let url = Bundle.main.url(forResource: "motor", withExtension: "js"),
           let codigo = try? String(contentsOf: url, encoding: .utf8) {
            contexto.evaluateScript(codigo)
        }
    }

    private func llamar(_ funcion: String, _ e: Escaneo) throws -> String {
        error = nil
        let json = JSONEncoder()
        let d = String(decoding: try json.encode(e.datos), as: UTF8.self)
        let o = String(decoding: try json.encode(e.opciones), as: UTF8.self)
        let r = contexto.objectForKeyedSubscript(funcion)?.call(withArguments: [d, o])
        if let error { throw Falla(texto: "Error del motor: \(error)") }
        guard let r, r.isString, let texto = r.toString() else { throw Falla(texto: "El motor no respondió.") }
        return texto
    }

    func planta(_ e: Escaneo) throws -> Planta {
        try JSONDecoder().decode(Planta.self, from: Data(try llamar("calcular", e).utf8))
    }

    func dxf(_ e: Escaneo) throws -> Data {
        let texto = try llamar("exportarDXF", e)
        return texto.data(using: .windowsCP1252, allowLossyConversion: true) ?? Data(texto.utf8)
    }
}

struct Falla: LocalizedError {
    var texto: String
    var errorDescription: String? { texto }
}

/// Guarda cada escaneo en Archivos > En mi iPhone > Relevador.
final class Biblioteca: ObservableObject {
    @Published var escaneos: [Escaneo] = []
    @Published var falla: String?
    private let raiz = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Escaneos", isDirectory: true)

    init() {
        let carpetas = (try? FileManager.default.contentsOfDirectory(at: raiz, includingPropertiesForKeys: nil)) ?? []
        escaneos = carpetas.compactMap { c in
            guard let d = try? Data(contentsOf: c.appendingPathComponent("datos.json")) else { return nil }
            return try? JSONDecoder().decode(Escaneo.self, from: d)
        }.sorted { $0.fecha > $1.fecha }
    }

    func carpeta(_ e: Escaneo) -> URL { raiz.appendingPathComponent(e.id.uuidString, isDirectory: true) }
    func modelo(_ e: Escaneo) -> URL { carpeta(e).appendingPathComponent("Modelo3D.usdz") }
    func json(_ e: Escaneo) -> URL { carpeta(e).appendingPathComponent("datos.json") }

    func guardar(_ e: Escaneo) {
        do {
            try FileManager.default.createDirectory(at: carpeta(e), withIntermediateDirectories: true)
            try JSONEncoder().encode(e).write(to: json(e), options: .atomic)
            if let i = escaneos.firstIndex(where: { $0.id == e.id }) { escaneos[i] = e } else { escaneos.insert(e, at: 0) }
        } catch { falla = "No se pudo guardar: \(error.localizedDescription)" }
    }

    func borrar(_ e: Escaneo) {
        do {
            try FileManager.default.removeItem(at: carpeta(e))
            escaneos.removeAll { $0.id == e.id }
        } catch { falla = "No se pudo borrar: \(error.localizedDescription)" }
    }

    static func ejemplo() -> Escaneo? {
        guard let url = Bundle.main.url(forResource: "ejemplo", withExtension: "json"),
              let d = try? Data(contentsOf: url), let datos = try? JSONDecoder().decode(Datos.self, from: d) else { return nil }
        return Escaneo(nombre: "Ejemplo", datos: datos)
    }
}
