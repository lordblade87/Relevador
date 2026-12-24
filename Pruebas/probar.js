// Prueba el motor con ambientes inventados. Uso: node Pruebas/probar.js [carpeta de salida]
var M = require("../App/motor.js"), fs = require("fs"), assert = require("assert");
var sal = process.argv[2];
// Arma un ambiente a partir de vértices, con ruido y sentido de muros al azar, como los da el sensor.
function ambiente(v, ruido, sem) {
  function r() { sem = (sem * 16807) % 2147483647; return (sem / 2147483647 - 0.5) * 2 * ruido; }
  return { puertas: [], ventanas: [], vanos: [], muebles: [], muros: v.map(function (p, i) {
    var q = v[(i + 1) % v.length], dx = q[0] - p[0], dy = q[1] - p[1], l = Math.hypot(dx, dy), s = i % 2 ? 1 : -1;
    return { id: "m" + i, x: (p[0] + q[0]) / 2 + r(), y: (p[1] + q[1]) / 2 + r(), ux: s * dx / l, uy: s * dy / l, ancho: l + r(), alto: 2.6 };
  }) };
}
function giro(d, g) {
  var c = Math.cos(g), s = Math.sin(g);
  ["muros", "puertas", "ventanas", "vanos", "muebles"].forEach(function (k) { d[k].forEach(function (o) {
    var x = o.x, y = o.y, u = o.ux, w = o.uy; o.x = c * x - s * y; o.y = s * x + c * y; o.ux = c * u - s * w; o.uy = s * u + c * w; }); });
  return d;
}
function ele(ruido, sem) {
  var d = ambiente([[0, 0], [5, 0], [5, 3], [3, 3], [3, 5], [0, 5]], ruido, sem);
  d.puertas.push({ id: "p1", x: 1, y: 0.01, ux: 1, uy: 0, ancho: 0.8, alto: 2.05, base: 0, muro: "m0" });
  d.ventanas.push({ id: "v1", x: 5, y: 1.5, ux: 0, uy: 1, ancho: 1.5, alto: 1.1, base: 0.9, muro: "m1" });
  d.vanos.push({ id: "h1", x: 0, y: 3.5, ux: 0, uy: 1, ancho: 1.2, alto: 2.1, base: 0 });
  d.muebles.push({ x: 1.2, y: 4, ux: 1, uy: 0, ancho: 1.4, fondo: 1.9, nombre: "Cama" });
  return d;
}
function cerca(a, b, t, q) { assert(Math.abs(a - b) <= t, q + ": dio " + a + " y esperaba " + b); }
var r = M.planta(ele(0, 1), {});
assert(r.cerrado); cerca(r.area, 21, 1e-6, "superficie L");
assert.deepStrictEqual(r.avisos, []); assert.strictEqual(r.aberturas.length, 3);
// Los muros quedan afuera de la cara interior: contorno exterior de 5,30 m.
var xs = []; r.entidades.forEach(function (e) { if (e.capa === "MUROS") e.pts.forEach(function (p) { xs.push(p[0]); }); });
cerca(Math.min.apply(0, xs), -0.15, 1e-6, "cara exterior izq"); cerca(Math.max.apply(0, xs), 5.15, 1e-6, "cara exterior der");
// Área de muros dibujada = anillo exterior - interior - aberturas.
var am = 0; r.entidades.forEach(function (e) { if (e.capa === "MUROS") { var s = 0; e.pts.forEach(function (p, i) { var q = e.pts[(i + 1) % e.pts.length]; s += p[0] * q[1] - p[1] * q[0]; }); am += Math.abs(s) / 2; } });
cerca(am, (5.3 * 5.3 - 4) - 21 - 0.15 * (0.8 + 1.5 + 1.2), 1e-6, "superficie de muros");
// Con ruido de 3 cm y girado a cualquier ángulo debe seguir cerrando.
for (var i = 1; i <= 300; i++) {
  var q = M.planta(giro(ele(0.03, i * 77), i * 0.137), {});
  assert(q.cerrado, "no cerró con semilla " + i); cerca(q.area, 21, 1.2, "superficie con ruido"); assert.strictEqual(q.aberturas.length, 3);
}
// Ajuste con cinta: escala 1,02.
cerca(M.planta(ele(0, 1), { escala: 1.02 }).medidas[0].largo, 5.1, 1e-6, "escala");
// Casos incompletos: no debe romperse.
var ab = ele(0, 1); ab.muros.splice(2, 1); var a = M.planta(ab, {}); assert(!a.cerrado && a.avisos.length > 0);
M.dxf(M.planta({ muros: [], puertas: [], ventanas: [], vanos: [], muebles: [] }, {}), "m");
assert(!/\r\n8\r\nCOTAS/.test(M.exportarDXF(JSON.stringify(ele(0, 1)), '{"ocultas":["COTAS"]}')), "capa oculta");
// El ejemplo que trae la app tiene que ser válido.
var ej = M.planta(JSON.parse(fs.readFileSync(__dirname + "/../App/ejemplo.json", "utf8")), {}); assert(ej.cerrado && !ej.avisos.length, "ejemplo");
if (sal) {
  fs.writeFileSync(sal + "/ele_m.dxf", M.exportarDXF(JSON.stringify(ele(0, 1)), '{"unidad":"m"}'), "latin1");
  fs.writeFileSync(sal + "/ele_mm.dxf", M.exportarDXF(JSON.stringify(giro(ele(0.02, 9), 0.4)), '{"unidad":"mm","espesor":0.2,"puertas":{"p1":3}}'), "latin1");
  fs.writeFileSync(sal + "/abierto.dxf", M.exportarDXF(JSON.stringify(ab), '{"unidad":"cm"}'), "latin1");
}
console.log("Motor OK");
