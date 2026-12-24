// Motor de Relevador: convierte un escaneo en planta 2D y en DXF.
// Entrada en metros. Planta: x a la derecha, y hacia arriba (vista desde arriba, sin espejar).
"use strict";

var CAPAS = [
  // nombre, color DXF, tipo de línea
  ["MUROS", 7, "CONTINUOUS"],
  ["PUERTAS", 1, "CONTINUOUS"],
  ["VENTANAS", 5, "CONTINUOUS"],
  ["VANOS", 6, "DASHED"],
  ["MOBILIARIO", 30, "CONTINUOUS"],
  ["COTAS", 3, "CONTINUOUS"],
  ["TEXTOS", 2, "CONTINUOUS"]
];

function resta(a, b) { return [a[0] - b[0], a[1] - b[1]]; }
function mas(p, d, k) { return [p[0] + d[0] * k, p[1] + d[1] * k]; }
function punto(a, b) { return a[0] * b[0] + a[1] * b[1]; }
function cruz(a, b) { return a[0] * b[1] - a[1] * b[0]; }
function largo(a) { return Math.sqrt(a[0] * a[0] + a[1] * a[1]); }
function dist(a, b) { return largo(resta(a, b)); }
function medio(a, b) { return [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]; }

function cruce(p, u, q, v) {
  var den = cruz(u, v);
  if (Math.abs(den) < 0.17) return null; // casi paralelas (menos de 10 grados)
  return mas(p, u, cruz(resta(q, p), v) / den);
}

// Cuenta cruces de una semirrecta contra los muros: impar = adentro.
function adentro(p, muros) {
  var votos = 0, dirs = [[0.9211, 0.3894], [-0.3233, 0.9463], [-0.7431, -0.6691]];
  dirs.forEach(function (d) {
    var n = 0;
    muros.forEach(function (m) {
      var s = resta(m.b, m.a), den = cruz(d, s);
      if (Math.abs(den) < 1e-9) return;
      var w = resta(m.a, p), t = cruz(w, s) / den, r = cruz(w, d) / den;
      if (t > 0 && r >= 0 && r < 1) n++;
    });
    if (n % 2 === 1) votos++;
  });
  return votos >= 2;
}

function prepararMuros(datos, k, esp) {
  var muros = datos.muros.filter(function (m) { return m.ancho * k > 0.05; }).map(function (m) {
    var u = [m.ux, m.uy], l = largo(u) || 1;
    u = [u[0] / l, u[1] / l];
    var c = [m.x * k, m.y * k], h = m.ancho * k / 2;
    return { id: m.id, a: mas(c, u, -h), b: mas(c, u, h), alto: m.alto * k, union: [null, null] };
  });
  // Unir esquinas: cada punta con la punta libre más cercana de otro muro.
  var pares = [];
  muros.forEach(function (m, i) {
    muros.forEach(function (n, j) {
      if (j <= i) return;
      [0, 1].forEach(function (e) {
        [0, 1].forEach(function (f) {
          var d = dist(e ? m.b : m.a, f ? n.b : n.a);
          if (d < 0.35) pares.push([d, i, e, j, f]);
        });
      });
    });
  });
  pares.sort(function (p, q) { return p[0] - q[0]; });
  pares.forEach(function (p) {
    var m = muros[p[1]], n = muros[p[3]], e = p[2], f = p[4];
    if (m.union[e] || n.union[f]) return;
    var pm = e ? m.b : m.a, pn = f ? n.b : n.a;
    var x = cruce(m.a, resta(m.b, m.a), n.a, resta(n.b, n.a));
    // Si son casi paralelos (o el cruce cae lejos) se usa el punto medio.
    if (!x || dist(x, pm) > 0.6 || dist(x, pn) > 0.6) x = medio(pm, pn);
    if (e) m.b = x; else m.a = x;
    if (f) n.b = x; else n.a = x;
    m.union[e] = { muro: p[3], punta: f };
    n.union[f] = { muro: p[1], punta: e };
  });
  muros = muros.map(function (m) {
    m.l = dist(m.a, m.b);
    m.u = m.l > 0 ? [(m.b[0] - m.a[0]) / m.l, (m.b[1] - m.a[1]) / m.l] : [1, 0];
    return m;
  });
  var cx = 0, cy = 0;
  muros.forEach(function (m) { var c = medio(m.a, m.b); cx += c[0] / muros.length; cy += c[1] / muros.length; });
  muros.forEach(function (m) {
    var n = [-m.u[1], m.u[0]], c = medio(m.a, m.b);
    var mas1 = adentro(mas(c, n, 0.05), muros), menos1 = adentro(mas(c, n, -0.05), muros);
    m.medianero = mas1 && menos1;
    var afuera = mas1 !== menos1 ? (mas1 ? -1 : 1) : (punto(n, resta(c, [cx, cy])) >= 0 ? 1 : -1);
    m.n = [n[0] * afuera, n[1] * afuera]; // hacia afuera
    // El sensor mide la cara interior: el espesor crece hacia afuera.
    m.d0 = m.medianero ? -esp / 2 : 0;
    m.d1 = m.medianero ? esp / 2 : esp;
  });
  // Ingletes de las dos caras del muro.
  muros.forEach(function (m) {
    m.caras = [m.d0, m.d1].map(function (d) {
      return [0, 1].map(function (e) {
        var p = mas(e ? m.b : m.a, m.n, d), un = m.union[e];
        if (!un) return p;
        var o = muros[un.muro];
        // Sentido coherente: al dar vuelta la esquina, "afuera" sigue siendo afuera.
        var signo = 1;
        if (m.medianero || o.medianero) {
          var dm = e ? [-m.u[0], -m.u[1]] : m.u, dn = un.punta ? [-o.u[0], -o.u[1]] : o.u;
          signo = cruz(dm, m.n) * cruz(dn, o.n) < 0 ? 1 : -1;
        }
        var dOtro = signo > 0 ? (d === m.d0 ? o.d0 : o.d1) : (d === m.d0 ? o.d1 : o.d0);
        var x = cruce(p, m.u, mas(o.a, o.n, dOtro), o.u);
        return x && dist(x, p) < 3 * esp + 0.05 ? x : p;
      });
    });
  });
  return muros;
}

// Área interior si los muros forman un contorno cerrado.
function areaCerrada(muros) {
  if (muros.length < 3) return null;
  var visto = {}, pts = [], i = 0, e = 0;
  for (var paso = 0; paso <= muros.length; paso++) {
    if (visto[i]) break;
    visto[i] = true;
    var m = muros[i];
    pts.push(e ? m.b : m.a);
    var sig = m.union[e ? 0 : 1];
    if (!sig) return null;
    i = sig.muro; e = sig.punta;
  }
  if (i !== 0 || pts.length < 3) return null;
  return areaPoligono(pts);
}

function areaPoligono(pts) {
  var s = 0;
  pts.forEach(function (p, i) { s += cruz(p, pts[(i + 1) % pts.length]); });
  return Math.abs(s) / 2;
}

function num(v, dec) { return (Math.round(v * Math.pow(10, dec)) / Math.pow(10, dec)).toFixed(dec); }

// Devuelve entidades en metros: {t:"l"|"a"|"p"|"x", capa, ...}
function planta(datos, op) {
  op = op || {};
  var k = op.escala > 0 ? op.escala : 1;
  var esp = op.espesor > 0 ? op.espesor : 0.15;
  var giros = op.puertas || {};
  var ent = [], avisos = [], muros = prepararMuros(datos, k, esp);
  function linea(capa, a, b) { if (dist(a, b) > 1e-4) ent.push({ t: "l", capa: capa, a: a, b: b }); }
  function poli(capa, pts) { ent.push({ t: "p", capa: capa, pts: pts }); }
  function texto(capa, p, s, h, ang) { ent.push({ t: "x", capa: capa, p: p, s: s, h: h, ang: ang || 0 }); }
  function legible(u) {
    var g = Math.atan2(u[1], u[0]) * 180 / Math.PI;
    if (g > 90.01) g -= 180; if (g <= -89.99) g += 180;
    return g;
  }
  if (!muros.length) avisos.push("No se detectaron muros. Volvé a escanear más despacio.");
  if (datos.curvos) avisos.push("Hay muros curvos: se dibujaron rectos.");

  // Asignar cada abertura a su muro.
  var aberturas = [];
  [["puertas", "PUERTAS"], ["ventanas", "VENTANAS"], ["vanos", "VANOS"]].forEach(function (par) {
    (datos[par[0]] || []).forEach(function (o) {
      var c = [o.x * k, o.y * k], mejor = null, dm = 1e9;
      muros.forEach(function (m) {
        var s = punto(resta(c, m.a), m.u), sc = Math.max(0, Math.min(m.l, s));
        var d = dist(c, mas(m.a, m.u, sc));
        if (Math.abs(m.u[0] * o.ux + m.u[1] * o.uy) < 0.7) d += 1; // no es paralela a ese muro
        if (o.muro && o.muro === m.id) d -= 0.5;
        if (d < dm) { dm = d; mejor = m; }
      });
      if (!mejor || dm > 0.6) { avisos.push("Una abertura quedó sin muro y no se dibujó."); return; }
      var s0 = punto(resta(c, mejor.a), mejor.u), w = o.ancho * k / 2;
      var i = Math.max(0, s0 - w), f = Math.min(mejor.l, s0 + w);
      if (f - i < 0.1) { avisos.push("Una abertura muy chica no se dibujó."); return; }
      aberturas.push({ id: o.id, capa: par[1], muro: mejor, i: i, f: f, alto: o.alto * k, antepecho: Math.max(0, (o.base || 0) * k) });
    });
  });

  // Muros, cortados en cada abertura.
  muros.forEach(function (m) {
    var cortes = aberturas.filter(function (o) { return o.muro === m; }).sort(function (a, b) { return a.i - b.i; });
    var tramos = [], pos = 0;
    cortes.forEach(function (o) { if (o.i - pos > 0.005) tramos.push([pos, o.i]); pos = Math.max(pos, o.f); });
    if (m.l - pos > 0.005) tramos.push([pos, m.l]);
    tramos.forEach(function (t) {
      function esquina(cara, s) {
        if (s === 0) return m.caras[cara][0];
        if (s === m.l) return m.caras[cara][1];
        return mas(mas(m.a, m.u, s), m.n, cara ? m.d1 : m.d0);
      }
      poli("MUROS", [esquina(0, t[0]), esquina(0, t[1]), esquina(1, t[1]), esquina(1, t[0])]);
    });
  });

  var cuenta = { PUERTAS: 0, VENTANAS: 0, VANOS: 0 }, lista = [];
  aberturas.forEach(function (o) {
    var m = o.muro, w = o.f - o.i, nro = ++cuenta[o.capa];
    function en(s, d) { return mas(mas(m.a, m.u, s), m.n, d); }
    var cod = { PUERTAS: "P", VENTANAS: "V", VANOS: "H" }[o.capa] + nro;
    var c = medio(en(o.i, 0), en(o.f, 0));
    if (o.capa === "PUERTAS") {
      var g = ((giros[o.id] || 0) % 4 + 4) % 4, bis = g & 1, haciaAfuera = g & 2;
      var cara = haciaAfuera ? m.d1 : m.d0, sg = haciaAfuera ? 1 : -1;
      var eje = en(bis ? o.f : o.i, cara), punta = en(bis ? o.i : o.f, cara), hoja = mas(eje, m.n, sg * w);
      linea("PUERTAS", eje, hoja);
      var a1 = Math.atan2(punta[1] - eje[1], punta[0] - eje[0]) * 180 / Math.PI;
      var a2 = Math.atan2(hoja[1] - eje[1], hoja[0] - eje[0]) * 180 / Math.PI;
      if (((a2 - a1) % 360 + 360) % 360 > 180) { var tmp = a1; a1 = a2; a2 = tmp; }
      ent.push({ t: "a", capa: "PUERTAS", c: eje, r: w, a1: (a1 + 360) % 360, a2: (a2 + 360) % 360 });
    } else if (o.capa === "VENTANAS") {
      poli("VENTANAS", [en(o.i, m.d0), en(o.f, m.d0), en(o.f, m.d1), en(o.i, m.d1)]);
      var mm = (m.d0 + m.d1) / 2;
      linea("VENTANAS", en(o.i, mm), en(o.f, mm));
    } else {
      linea("VANOS", en(o.i, m.d0), en(o.f, m.d0));
      linea("VANOS", en(o.i, m.d1), en(o.f, m.d1));
    }
    var det = cod + " " + num(w, 2) + "x" + num(o.alto, 2);
    if (o.capa === "VENTANAS") det += " ant." + num(o.antepecho, 2);
    texto("TEXTOS", mas(c, m.n, m.d1 + 0.16), det, 0.09, legible(m.u));
    lista.push({ id: o.id, capa: o.capa, cod: cod, detalle: det });
  });

  (datos.muebles || []).forEach(function (o) {
    var u = [o.ux, o.uy], l = largo(u) || 1; u = [u[0] / l, u[1] / l];
    var n = [-u[1], u[0]], c = [o.x * k, o.y * k], a = o.ancho * k / 2, b = o.fondo * k / 2;
    poli("MOBILIARIO", [mas(mas(c, u, -a), n, -b), mas(mas(c, u, a), n, -b), mas(mas(c, u, a), n, b), mas(mas(c, u, -a), n, b)]);
    if (Math.min(a, b) > 0.12) texto("MOBILIARIO", c, o.nombre, 0.08, legible(u));
  });

  // Cotas interiores de cada muro, por fuera del plano.
  var medidas = [];
  muros.forEach(function (m, i) {
    medidas.push({ id: m.id, nombre: "Muro " + (i + 1), largo: m.l, alto: m.alto });
    if (m.l < 0.3) return;
    var sep = m.d1 + 0.45, a = mas(m.a, m.n, sep), b = mas(m.b, m.n, sep), t = 0.05;
    linea("COTAS", a, b);
    [a, b].forEach(function (p) {
      linea("COTAS", mas(p, m.n, -0.1), mas(p, m.n, 0.06));
      linea("COTAS", [p[0] - t, p[1] - t], [p[0] + t, p[1] + t]);
    });
    texto("COTAS", mas(medio(a, b), m.n, 0.12), num(m.l, 2), 0.12, legible(m.u));
  });

  var area = areaCerrada(muros), cerrado = area !== null;
  if (muros.length && !cerrado) avisos.push("El contorno no cerró: revisá las esquinas marcadas o volvé a escanear.");
  if (!cerrado && datos.areaPiso > 0) area = datos.areaPiso * k * k;
  var altura = muros.reduce(function (h, m) { return Math.max(h, m.alto); }, 0);
  if (muros.length) {
    var x0 = 1e9, y0 = 1e9;
    ent.forEach(function (e) { (e.pts || [e.a, e.b, e.p, e.c]).forEach(function (p) { if (p) { x0 = Math.min(x0, p[0]); y0 = Math.min(y0, p[1]); } }); });
    ["Altura: " + num(altura, 2) + " m", "Superficie: " + (area ? num(area, 2) + " m2" + (cerrado ? "" : " (aprox.)") : "sin dato"),
     "Relevado con LiDAR - verificar medidas"].forEach(function (s, i) {
      ent.push({ t: "x", capa: "TEXTOS", p: [x0, y0 - 0.35 - i * 0.22], s: s, h: 0.12, ang: 0, izq: true });
    });
  }
  return { entidades: ent, medidas: medidas, aberturas: lista, avisos: avisos, area: area, cerrado: cerrado, altura: altura };
}

// DXF R12: lo abren AutoCAD, Revit, SketchUp, LightBurn, etc.
function dxf(res, unidad) {
  var f = { m: 1, cm: 100, mm: 1000 }[unidad] || 1, s = [];
  function g(c, v) { s.push(String(c), String(v)); }
  function n(v) { return (Math.abs(v) < 1e-9 ? 0 : v).toFixed(6); }
  function xy(p, c) { g(10 + (c || 0), n(p[0] * f)); g(20 + (c || 0), n(p[1] * f)); g(30 + (c || 0), "0.0"); }
  var ax = 1e9, ay = 1e9, bx = -1e9, by = -1e9;
  res.entidades.forEach(function (e) {
    (e.pts || [e.a, e.b, e.p, e.c]).forEach(function (p) {
      if (!p) return;
      ax = Math.min(ax, p[0]); ay = Math.min(ay, p[1]); bx = Math.max(bx, p[0]); by = Math.max(by, p[1]);
    });
  });
  if (ax > bx) { ax = ay = 0; bx = by = 1; }
  g(0, "SECTION"); g(2, "HEADER");
  g(9, "$ACADVER"); g(1, "AC1009");
  g(9, "$DWGCODEPAGE"); g(3, "ANSI_1252");
  g(9, "$EXTMIN"); xy([ax, ay]); g(9, "$EXTMAX"); xy([bx, by]);
  g(9, "$LTSCALE"); g(40, n(f));
  g(0, "ENDSEC");
  g(0, "SECTION"); g(2, "TABLES");
  g(0, "TABLE"); g(2, "LTYPE"); g(70, 2);
  g(0, "LTYPE"); g(2, "CONTINUOUS"); g(70, 0); g(3, "Solid line"); g(72, 65); g(73, 0); g(40, "0.0");
  g(0, "LTYPE"); g(2, "DASHED"); g(70, 0); g(3, "__ __ __"); g(72, 65); g(73, 2); g(40, "0.15"); g(49, "0.1"); g(49, "-0.05");
  g(0, "ENDTAB");
  g(0, "TABLE"); g(2, "LAYER"); g(70, CAPAS.length + 1);
  [["0", 7, "CONTINUOUS"]].concat(CAPAS).forEach(function (c) { g(0, "LAYER"); g(2, c[0]); g(70, 0); g(62, c[1]); g(6, c[2]); });
  g(0, "ENDTAB");
  g(0, "TABLE"); g(2, "STYLE"); g(70, 1);
  g(0, "STYLE"); g(2, "STANDARD"); g(70, 0); g(40, "0.0"); g(41, "1.0"); g(50, "0.0"); g(71, 0); g(42, "0.2"); g(3, "txt"); g(4, "");
  g(0, "ENDTAB"); g(0, "ENDSEC");
  g(0, "SECTION"); g(2, "ENTITIES");
  res.entidades.forEach(function (e) {
    if (e.t === "l") { g(0, "LINE"); g(8, e.capa); xy(e.a); xy(e.b, 1); }
    else if (e.t === "a") { g(0, "ARC"); g(8, e.capa); xy(e.c); g(40, n(e.r * f)); g(50, n(e.a1)); g(51, n(e.a2)); }
    else if (e.t === "p") {
      g(0, "POLYLINE"); g(8, e.capa); g(66, 1); xy([0, 0]); g(70, 1);
      e.pts.forEach(function (p) { g(0, "VERTEX"); g(8, e.capa); xy(p); });
      g(0, "SEQEND"); g(8, e.capa);
    } else if (e.t === "x") {
      g(0, "TEXT"); g(8, e.capa); xy(e.p); g(40, n(e.h * f)); g(1, e.s); g(50, n(e.ang));
      if (!e.izq) { g(72, 1); xy(e.p, 1); g(73, 2); }
    }
  });
  g(0, "ENDSEC"); g(0, "EOF");
  return s.join("\r\n") + "\r\n";
}

// Puente con la app: recibe y devuelve texto JSON.
function calcular(datosJSON, opJSON) { return JSON.stringify(planta(JSON.parse(datosJSON), JSON.parse(opJSON))); }
function exportarDXF(datosJSON, opJSON) {
  var op = JSON.parse(opJSON);
  var res = planta(JSON.parse(datosJSON), op), ocultas = op.ocultas || [];
  res.entidades = res.entidades.filter(function (e) { return ocultas.indexOf(e.capa) < 0; });
  return dxf(res, op.unidad);
}
if (typeof module !== "undefined") module.exports = { planta: planta, dxf: dxf, calcular: calcular, exportarDXF: exportarDXF };
