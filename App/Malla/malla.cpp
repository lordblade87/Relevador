// Pasos: limpiar -> campo de distancia con signo por número de vueltas (tapa huecos)
// -> corte de base -> malla nueva cerrada -> suavizar -> simplificar -> verificar.
#include "malla.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <new>
#include <numeric>
#include <queue>
#include <thread>
#include <unordered_map>
#include <vector>

namespace {
struct V3 { float x, y, z; };
inline V3 operator+(V3 a, V3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline V3 operator-(V3 a, V3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline V3 operator*(V3 a, float k) { return {a.x * k, a.y * k, a.z * k}; }
inline float dot(V3 a, V3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline V3 cross(V3 a, V3 b) { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
inline float norma(V3 a) { return std::sqrt(dot(a, a)); }
struct Tri { uint32_t v[3]; };
struct Malla { std::vector<V3> p; std::vector<Tri> t; };

inline uint64_t clave(uint32_t a, uint32_t b) { return a < b ? (uint64_t(a) << 32) | b : (uint64_t(b) << 32) | a; }

void paralelo(int n, const std::function<void(int)> &f) {
    int h = std::max(1u, std::min(8u, std::thread::hardware_concurrency()));
    std::atomic<int> sig{0};
    auto trabajo = [&] { for (int i; (i = sig++) < n;) f(i); };
    std::vector<std::thread> hilos;
    for (int i = 1; i < h; i++) hilos.emplace_back(trabajo);
    trabajo();
    for (auto &x : hilos) x.join();
}

struct Union {
    std::vector<uint32_t> p;
    explicit Union(size_t n) : p(n) { std::iota(p.begin(), p.end(), 0u); }
    uint32_t raiz(uint32_t a) { while (p[a] != a) { p[a] = p[p[a]]; a = p[a]; } return a; }
    void unir(uint32_t a, uint32_t b) { p[raiz(a)] = raiz(b); }
};

void caja(const std::vector<V3> &p, V3 &a, V3 &b) {
    a = {1e30f, 1e30f, 1e30f}; b = {-1e30f, -1e30f, -1e30f};
    for (auto &q : p) {
        a = {std::min(a.x, q.x), std::min(a.y, q.y), std::min(a.z, q.z)};
        b = {std::max(b.x, q.x), std::max(b.y, q.y), std::max(b.z, q.z)};
    }
}

// Une vértices repetidos y saca triángulos degenerados o duplicados.
void soldar(Malla &m) {
    V3 a, b; caja(m.p, a, b);
    float tol = std::max(1e-9f, std::max(b.x - a.x, std::max(b.y - a.y, b.z - a.z)) * 2e-6f);
    struct Q { int64_t x, y, z; bool operator==(const Q &o) const { return x == o.x && y == o.y && z == o.z; } };
    struct H { size_t operator()(const Q &q) const { return size_t(q.x * 73856093LL ^ q.y * 19349663LL ^ q.z * 83492791LL); } };
    std::unordered_map<Q, uint32_t, H> vistos; vistos.reserve(m.p.size() * 2);
    std::vector<uint32_t> mapa(m.p.size());
    std::vector<V3> np;
    for (size_t i = 0; i < m.p.size(); i++) {
        V3 q = m.p[i];
        Q k{llroundf((q.x - a.x) / tol), llroundf((q.y - a.y) / tol), llroundf((q.z - a.z) / tol)};
        auto r = vistos.emplace(k, uint32_t(np.size()));
        if (r.second) np.push_back(q);
        mapa[i] = r.first->second;
    }
    struct T3 { uint32_t a, b, c; bool operator==(const T3 &o) const { return a == o.a && b == o.b && c == o.c; } };
    struct HT { size_t operator()(const T3 &t) const { return (size_t(t.a) * 73856093u) ^ (size_t(t.b) * 19349663u) ^ (size_t(t.c) * 83492791u); } };
    std::unordered_map<T3, char, HT> tv; tv.reserve(m.t.size() * 2);
    std::vector<Tri> nt;
    for (auto t : m.t) {
        for (auto &v : t.v) v = mapa[v];
        if (t.v[0] == t.v[1] || t.v[1] == t.v[2] || t.v[0] == t.v[2]) continue;
        uint32_t s[3] = {t.v[0], t.v[1], t.v[2]}; std::sort(s, s + 3);
        if (tv.emplace(T3{s[0], s[1], s[2]}, 1).second) nt.push_back(t);
    }
    m.p.swap(np); m.t.swap(nt);
}

// Orienta las caras de forma coherente y hacia afuera. Devuelve cuántos huecos había.
int orientar(Malla &m) {
    struct A { int f[2]; int n; };
    std::unordered_map<uint64_t, A> ar; ar.reserve(m.t.size() * 2);
    for (size_t i = 0; i < m.t.size(); i++)
        for (int e = 0; e < 3; e++) {
            auto &x = ar[clave(m.t[i].v[e], m.t[i].v[(e + 1) % 3])];
            if (x.n < 2) x.f[x.n] = int(i);
            x.n++;
        }
    auto sentido = [&](const Tri &t, uint32_t a, uint32_t b) {
        for (int e = 0; e < 3; e++) if (t.v[e] == a && t.v[(e + 1) % 3] == b) return true;
        return false;
    };
    std::vector<char> visto(m.t.size(), 0);
    for (size_t s = 0; s < m.t.size(); s++) {
        if (visto[s]) continue;
        std::vector<int> comp{int(s)}; visto[s] = 1;
        for (size_t k = 0; k < comp.size(); k++) {
            Tri t = m.t[comp[k]];
            for (int e = 0; e < 3; e++) {
                uint32_t a = t.v[e], b = t.v[(e + 1) % 3];
                auto &x = ar[clave(a, b)];
                if (x.n != 2) continue;
                int o = x.f[0] == comp[k] ? x.f[1] : x.f[0];
                if (visto[o]) continue;
                visto[o] = 1;
                if (sentido(m.t[o], a, b)) std::swap(m.t[o].v[1], m.t[o].v[2]);
                comp.push_back(o);
            }
        }
        V3 c{0, 0, 0};
        for (int f : comp) c = c + m.p[m.t[f].v[0]];
        c = c * (1.f / comp.size());
        double vol = 0;
        for (int f : comp) { auto &t = m.t[f]; vol += dot(m.p[t.v[0]] - c, cross(m.p[t.v[1]] - c, m.p[t.v[2]] - c)); }
        if (vol < 0) for (int f : comp) std::swap(m.t[f].v[1], m.t[f].v[2]);
    }
    // Huecos: grupos conectados de aristas con una sola cara.
    std::unordered_map<uint32_t, uint32_t> borde; std::vector<std::pair<uint32_t, uint32_t>> ab;
    for (auto &x : ar) if (x.second.n == 1) {
        uint32_t a = uint32_t(x.first >> 32), b = uint32_t(x.first);
        auto i = borde.emplace(a, uint32_t(borde.size())).first->second;
        auto j = borde.emplace(b, uint32_t(borde.size())).first->second;
        ab.push_back({i, j});
    }
    Union u(borde.size()); for (auto &x : ab) u.unir(x.first, x.second);
    int n = 0; for (size_t i = 0; i < borde.size(); i++) n += u.raiz(uint32_t(i)) == i;
    return n;
}

// Número de vueltas rápido: árbol con aproximación de dipolo para lo lejano.
struct Vueltas {
    struct Nodo { V3 c, n, m[3]; float r; int izq, der, ini, fin; };
    const Malla &m;
    std::vector<int> ord; std::vector<V3> cen; std::vector<Nodo> nodos;
    explicit Vueltas(const Malla &x) : m(x), ord(x.t.size()), cen(x.t.size()) {
        std::iota(ord.begin(), ord.end(), 0);
        for (size_t i = 0; i < cen.size(); i++) cen[i] = (m.p[m.t[i].v[0]] + m.p[m.t[i].v[1]] + m.p[m.t[i].v[2]]) * (1.f / 3);
        nodos.reserve(cen.size()); armar(0, int(ord.size()));
    }
    int armar(int a, int b) {
        int id = int(nodos.size()); nodos.push_back({});
        V3 n{0, 0, 0}, c{0, 0, 0}, lo{1e30f, 1e30f, 1e30f}, hi{-1e30f, -1e30f, -1e30f}; float at = 0;
        for (int i = a; i < b; i++) {
            auto &t = m.t[ord[i]];
            V3 v = cross(m.p[t.v[1]] - m.p[t.v[0]], m.p[t.v[2]] - m.p[t.v[0]]) * .5f; float ar = norma(v) + 1e-20f;
            n = n + v; c = c + cen[ord[i]] * ar; at += ar;
            V3 q = cen[ord[i]];
            lo = {std::min(lo.x, q.x), std::min(lo.y, q.y), std::min(lo.z, q.z)};
            hi = {std::max(hi.x, q.x), std::max(hi.y, q.y), std::max(hi.z, q.z)};
        }
        c = c * (1 / at);
        V3 mm[3] = {{0, 0, 0}, {0, 0, 0}, {0, 0, 0}}; // término de segundo orden
        for (int i = a; i < b; i++) {
            auto &t = m.t[ord[i]]; V3 v = cross(m.p[t.v[1]] - m.p[t.v[0]], m.p[t.v[2]] - m.p[t.v[0]]) * .5f, q = cen[ord[i]] - c;
            mm[0] = mm[0] + q * v.x; mm[1] = mm[1] + q * v.y; mm[2] = mm[2] + q * v.z;
        }
        float r = 0;
        for (int i = a; i < b; i++) for (auto v : m.t[ord[i]].v) r = std::max(r, norma(m.p[v] - c));
        int izq = -1, der = -1;
        if (b - a > 8) {
            V3 d = hi - lo; int e = d.x > d.y ? (d.x > d.z ? 0 : 2) : (d.y > d.z ? 1 : 2);
            int md = (a + b) / 2;
            std::nth_element(ord.begin() + a, ord.begin() + md, ord.begin() + b, [&](int x, int y) {
                const float *p = &cen[x].x, *q = &cen[y].x; return p[e] < q[e]; });
            izq = armar(a, md); der = armar(md, b);
        }
        nodos[id] = {c, n, {mm[0], mm[1], mm[2]}, r, izq, der, a, b};
        return id;
    }
    float en(V3 q, float lejos = 5.3f) const {
        int pila[64], n = 0; pila[n++] = 0; double w = 0;
        while (n) {
            const Nodo &d = nodos[pila[--n]];
            V3 v = d.c - q; float l2 = dot(v, v);
            if (l2 > lejos * d.r * d.r) {
                float i3 = 1 / (l2 * std::sqrt(l2));
                float q2 = v.x * dot(d.m[0], v) + v.y * dot(d.m[1], v) + v.z * dot(d.m[2], v);
                w += i3 * (dot(d.n, v) + d.m[0].x + d.m[1].y + d.m[2].z - 3 * q2 / l2);
                continue;
            }
            if (d.izq >= 0) { pila[n++] = d.izq; pila[n++] = d.der; continue; }
            for (int i = d.ini; i < d.fin; i++) {
                auto &t = m.t[ord[i]];
                V3 a = m.p[t.v[0]] - q, b = m.p[t.v[1]] - q, c = m.p[t.v[2]] - q;
                float la = norma(a), lb = norma(b), lc = norma(c);
                float den = la * lb * lc + dot(a, b) * lc + dot(b, c) * la + dot(c, a) * lb;
                w += 2 * std::atan2(dot(a, cross(b, c)), den);
            }
        }
        return float(w / (4 * M_PI));
    }
};

// Parte los triángulos largos: el árbol trabaja mucho más rápido con piezas parejas.
Malla partir(const Malla &m, float largo) {
    Malla r; r.p = m.p; std::vector<Tri> pila = m.t;
    while (!pila.empty()) {
        Tri t = pila.back(); pila.pop_back(); int e = 0; float mx = 0;
        for (int k = 0; k < 3; k++) { V3 d = r.p[t.v[k]] - r.p[t.v[(k + 1) % 3]]; float l = dot(d, d); if (l > mx) { mx = l; e = k; } }
        if (mx <= largo * largo || r.t.size() + pila.size() > 2000000) { r.t.push_back(t); continue; }
        uint32_t a = t.v[e], b = t.v[(e + 1) % 3], c = t.v[(e + 2) % 3], n = uint32_t(r.p.size());
        r.p.push_back((r.p[a] + r.p[b]) * .5f); pila.push_back({{a, n, c}}); pila.push_back({{n, b, c}});
    }
    return r;
}

float dist2Tri(V3 p, V3 a, V3 b, V3 c) {
    V3 ab = b - a, ac = c - a, ap = p - a;
    float d1 = dot(ab, ap), d2 = dot(ac, ap);
    if (d1 <= 0 && d2 <= 0) return dot(ap, ap);
    V3 bp = p - b; float d3 = dot(ab, bp), d4 = dot(ac, bp);
    if (d3 >= 0 && d4 <= d3) return dot(bp, bp);
    float vc = d1 * d4 - d3 * d2;
    if (vc <= 0 && d1 >= 0 && d3 <= 0) { V3 q = ap - ab * (d1 / (d1 - d3)); return dot(q, q); }
    V3 cp = p - c; float d5 = dot(ab, cp), d6 = dot(ac, cp);
    if (d6 >= 0 && d5 <= d6) return dot(cp, cp);
    float vb = d5 * d2 - d1 * d6;
    if (vb <= 0 && d2 >= 0 && d6 <= 0) { V3 q = ap - ac * (d2 / (d2 - d6)); return dot(q, q); }
    float va = d3 * d6 - d5 * d4;
    if (va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0) { V3 q = bp - (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6))); return dot(q, q); }
    V3 n = cross(ab, ac); float l = dot(n, n);
    if (l < 1e-30f) return dot(ap, ap);
    float h = dot(n, ap); return h * h / l;
}

struct Rejilla {
    int nx, ny, nz; float h; V3 o; std::vector<float> f;
    size_t i(int x, int y, int z) const { return (size_t(z) * ny + y) * nx + x; }
    V3 p(int x, int y, int z) const { return {o.x + x * h, o.y + y * h, o.z + z * h}; }
};

void campo(const Malla &m, Rejilla &g) {
    const float banda = 2.5f * g.h;
    std::fill(g.f.begin(), g.f.end(), banda * banda);
    // Distancia sin signo, por franjas en z para poder repartir el trabajo.
    std::vector<std::vector<int>> franja((g.nz + 15) / 16);
    auto rango = [&](const Tri &t, int e, int n, int &a, int &b) {
        const float *q[3] = {&m.p[t.v[0]].x, &m.p[t.v[1]].x, &m.p[t.v[2]].x}; float o = (&g.o.x)[e];
        float lo = std::min(q[0][e], std::min(q[1][e], q[2][e])), hi = std::max(q[0][e], std::max(q[1][e], q[2][e]));
        a = std::max(0, int(std::ceil((lo - banda - o) / g.h))); b = std::min(n - 1, int(std::floor((hi + banda - o) / g.h)));
    };
    for (size_t k = 0; k < m.t.size(); k++) { int a, b; rango(m.t[k], 2, g.nz, a, b); for (int s = a / 16; s <= b / 16; s++) franja[s].push_back(int(k)); }
    paralelo(int(franja.size()), [&](int s) {
        for (int k : franja[s]) {
            auto &t = m.t[k]; V3 A = m.p[t.v[0]], B = m.p[t.v[1]], C = m.p[t.v[2]];
            int x0, x1, y0, y1, z0, z1; rango(t, 0, g.nx, x0, x1); rango(t, 1, g.ny, y0, y1); rango(t, 2, g.nz, z0, z1);
            z0 = std::max(z0, s * 16); z1 = std::min(z1, s * 16 + 15);
            V3 n = cross(B - A, C - A); float l = norma(n); n = l > 0 ? n * (1 / l) : V3{0, 0, 0};
            for (int z = z0; z <= z1; z++) for (int y = y0; y <= y1; y++) for (int x = x0; x <= x1; x++) {
                V3 q = g.p(x, y, z); float &d = g.f[g.i(x, y, z)], h = dot(n, q - A);
                if (h * h < d) d = std::min(d, dist2Tri(q, A, B, C));
            }
        }
    });
    // Signo por número de vueltas. Lejos de la superficie se resuelve por bloques.
    Malla fina = partir(m, 16 * g.h); Vueltas w(fina);
    const int B = 4; int bx = (g.nx + B - 1) / B, by = (g.ny + B - 1) / B, bz = (g.nz + B - 1) / B;
    std::vector<int8_t> bl(size_t(bx) * by * bz); // 1 afuera, -1 adentro, 0 calcular fino
    auto ib = [&](int x, int y, int z) { return (size_t(z) * by + y) * bx + x; };
    const float lleno = banda * banda * 0.9999f;
    paralelo(bz, [&](int z) {
        for (int y = 0; y < by; y++) for (int x = 0; x < bx; x++) {
            bool cerca = false;
            for (int c = z * B; c < std::min(g.nz, z * B + B) && !cerca; c++) for (int b = y * B; b < std::min(g.ny, y * B + B) && !cerca; b++)
                for (int a = x * B; a < std::min(g.nx, x * B + B); a++) if (g.f[g.i(a, b, c)] < lleno) { cerca = true; break; }
            int8_t v = 0;
            if (!cerca) {
                float q = w.en(g.p(x * B, y * B, z * B) + V3{1.5f, 1.5f, 1.5f} * g.h) - .5f;
                if (std::fabs(q) > .4f) v = q > 0 ? -1 : 1;
            }
            bl[ib(x, y, z)] = v;
        }
    });
    auto fijo = bl;
    for (int z = 0; z < bz; z++) for (int y = 0; y < by; y++) for (int x = 0; x < bx; x++) {
        int8_t v = bl[ib(x, y, z)]; if (!v) continue;
        if ((x + 1 < bx && bl[ib(x + 1, y, z)] == -v) || (x && bl[ib(x - 1, y, z)] == -v) || (y + 1 < by && bl[ib(x, y + 1, z)] == -v) ||
            (y && bl[ib(x, y - 1, z)] == -v) || (z + 1 < bz && bl[ib(x, y, z + 1)] == -v) || (z && bl[ib(x, y, z - 1)] == -v)) fijo[ib(x, y, z)] = 0;
    }
    paralelo(bz, [&](int z) {
        for (int y = 0; y < by; y++) for (int x = 0; x < bx; x++) {
            int8_t v = fijo[ib(x, y, z)];
            for (int c = z * B; c < std::min(g.nz, z * B + B); c++) for (int b = y * B; b < std::min(g.ny, y * B + B); b++)
                for (int a = x * B; a < std::min(g.nx, x * B + B); a++) {
                    float &f = g.f[g.i(a, b, c)];
                    if (v) { f = v * banda; continue; }
                    float q = w.en(g.p(a, b, c)) - .5f;
                    if (std::fabs(q) < .06f) q = w.en(g.p(a, b, c), 40) - .5f; // en un hueco: más precisión
                    // En los huecos manda el número de vueltas: ahí la tapa sale lisa.
                    float d = std::min(std::sqrt(f), 2 * banda * std::fabs(q));
                    f = q > 0 ? -d : d;
                }
        }
    });
}

// Evita contactos por una arista o una esquina: así la malla nueva siempre es válida.
void sinContactos(Rejilla &g) {
    const float eps = -1e-3f * g.h;
    for (int vuelta = 0; vuelta < 60; vuelta++) {
        std::atomic<int> cambios{0};
        auto pasada = [&](int z) {
            for (int y = 0; y + 1 < g.ny; y++) for (int x = 0; x + 1 < g.nx; x++) {
                size_t c[8]; int m = 0;
                for (int k = 0; k < 8; k++) { c[k] = g.i(x + (k & 1), y + (k >> 1 & 1), z + (k >> 2)); if (g.f[c[k]] < 0) m |= 1 << k; }
                if (m == 0 || m == 255) continue;
                static const int caras[6][4] = {{0, 1, 3, 2}, {4, 5, 7, 6}, {0, 1, 5, 4}, {2, 3, 7, 6}, {0, 2, 6, 4}, {1, 3, 7, 5}};
                int cual = -1;
                auto menor = [&](int a, int b) { return g.f[c[a]] < g.f[c[b]] ? a : b; };
                for (auto &q : caras) {
                    bool a = m >> q[0] & 1, b = m >> q[1] & 1, d = m >> q[2] & 1, e = m >> q[3] & 1;
                    if (a == d && b == e && a != b) { cual = a ? menor(q[1], q[3]) : menor(q[0], q[2]); break; }
                }
                if (cual < 0) for (int k = 0; k < 4; k++) {
                    int par = 1 << k | 1 << (7 - k);
                    if (m == par) { for (int j = 0; j < 8; j++) if (!(par >> j & 1) && (cual < 0 || g.f[c[j]] < g.f[c[cual]])) cual = j; }
                    else if (m == (255 & ~par)) cual = menor(k, 7 - k);
                }
                if (cual >= 0) { g.f[c[cual]] = eps; cambios++; }
            }
        };
        for (int par = 0; par < 2; par++) paralelo((g.nz - par) / 2, [&](int k) { int z = 2 * k + par; if (z + 1 < g.nz) pasada(z); });
        if (!cambios) break;
    }
}

Malla extraer(const Rejilla &g) {
    Malla m; size_t capa = size_t(g.nx) * g.ny;
    std::vector<uint32_t> ant(capa), act(capa);
    static const int ar[12][2] = {{0, 1}, {2, 3}, {4, 5}, {6, 7}, {0, 2}, {1, 3}, {4, 6}, {5, 7}, {0, 4}, {1, 5}, {2, 6}, {3, 7}};
    for (int z = 0; z + 1 < g.nz; z++) {
        std::swap(ant, act);
        for (int y = 0; y + 1 < g.ny; y++) for (int x = 0; x + 1 < g.nx; x++) {
            float v[8]; int s = 0;
            const float *b = &g.f[g.i(x, y, z)];
            v[0] = b[0]; v[1] = b[1]; v[2] = b[g.nx]; v[3] = b[g.nx + 1];
            b += capa; v[4] = b[0]; v[5] = b[1]; v[6] = b[g.nx]; v[7] = b[g.nx + 1];
            for (int k = 0; k < 8; k++) s |= (v[k] < 0) << k;
            if (s == 0 || s == 255) continue;
            V3 q{0, 0, 0}; int n = 0;
            for (auto &e : ar) if ((s >> e[0] & 1) != (s >> e[1] & 1)) {
                float t = v[e[0]] / (v[e[0]] - v[e[1]]); int a = e[0], c = e[1];
                q = q + V3{(a & 1) + t * ((c & 1) - (a & 1)), (a >> 1 & 1) + t * ((c >> 1 & 1) - (a >> 1 & 1)), (a >> 2) + t * ((c >> 2) - (a >> 2))}; n++;
            }
            size_t i = size_t(y) * g.nx + x; act[i] = uint32_t(m.p.size());
            m.p.push_back(g.p(x, y, z) + q * (g.h / n));
            auto cara = [&](uint32_t a, uint32_t b2, uint32_t c, uint32_t d, bool inv) {
                if (inv) std::swap(b2, d);
                V3 u = m.p[a] - m.p[c], w = m.p[b2] - m.p[d];
                if (dot(u, u) <= dot(w, w)) { m.t.push_back({{a, b2, c}}); m.t.push_back({{a, c, d}}); }
                else { m.t.push_back({{b2, c, d}}); m.t.push_back({{b2, d, a}}); }
            };
            bool d0 = s & 1;
            if (d0 != bool(s & 2) && y && z) cara(act[i], act[i - g.nx], ant[i - g.nx], ant[i], !d0);
            if (d0 != bool(s & 4) && x && z) cara(act[i], ant[i], ant[i - 1], act[i - 1], !d0);
            if (d0 != bool(s & 16) && x && y) cara(act[i], act[i - 1], act[i - 1 - g.nx], act[i - g.nx], !d0);
        }
    }
    return m;
}

double volumen(const Malla &m) {
    double v = 0; for (auto &t : m.t) v += double(dot(m.p[t.v[0]], cross(m.p[t.v[1]], m.p[t.v[2]]))); return v / 6;
}

void compactar(Malla &m) {
    std::vector<uint32_t> mapa(m.p.size(), UINT32_MAX); std::vector<V3> p;
    for (auto &t : m.t) for (auto &v : t.v) { if (mapa[v] == UINT32_MAX) { mapa[v] = uint32_t(p.size()); p.push_back(m.p[v]); } v = mapa[v]; }
    m.p.swap(p);
}

// Se queda con la pieza principal (y otras grandes); descarta migas y cavidades cerradas.
int quitarSueltos(Malla &m, bool rellenar) {
    Union u(m.p.size()); for (auto &t : m.t) { u.unir(t.v[0], t.v[1]); u.unir(t.v[1], t.v[2]); }
    std::unordered_map<uint32_t, double> vol;
    for (auto &t : m.t) vol[u.raiz(t.v[0])] += double(dot(m.p[t.v[0]], cross(m.p[t.v[1]], m.p[t.v[2]]))) / 6;
    double mx = 0; for (auto &x : vol) mx = std::max(mx, x.second);
    int n = 0; std::unordered_map<uint32_t, bool> ok;
    for (auto &x : vol) { bool q = x.second > 0.05 * mx || (!rellenar && x.second < -0.001 * mx); ok[x.first] = q; n += !q && x.second > 0; }
    m.t.erase(std::remove_if(m.t.begin(), m.t.end(), [&](const Tri &t) { return !ok[u.raiz(t.v[0])]; }), m.t.end());
    compactar(m); return n;
}

void suavizar(Malla &m, int vueltas, float base) {
    if (!vueltas) return;
    std::vector<V3> s(m.p.size()); std::vector<float> c(m.p.size());
    for (int k = 0; k < vueltas * 2; k++) {
        float f = k & 1 ? -.53f : .5f;
        std::fill(s.begin(), s.end(), V3{0, 0, 0}); std::fill(c.begin(), c.end(), 0.f);
        for (auto &t : m.t) for (int e = 0; e < 3; e++) { uint32_t a = t.v[e], b = t.v[(e + 1) % 3]; s[a] = s[a] + m.p[b]; c[a]++; }
        for (size_t i = 0; i < m.p.size(); i++) {
            if (c[i] == 0) continue;
            V3 d = (s[i] * (1 / c[i]) - m.p[i]) * f;
            if (m.p[i].z <= base) d.z = 0; // la base queda plana
            m.p[i] = m.p[i] + d; if (m.p[i].z < base && d.z != 0) m.p[i].z = base;
        }
    }
}

// Simplificación por cuádricas, solo si la malla sigue siendo válida después de cada paso.
struct Cuad {
    double a[10] = {0}, w = 0;
    void plano(V3 n, V3 p, double k) {
        double x = n.x, y = n.y, z = n.z, d = -(x * p.x + y * p.y + z * p.z), q[10] = {x * x, x * y, x * z, x * d, y * y, y * z, y * d, z * z, z * d, d * d};
        for (int i = 0; i < 10; i++) a[i] += k * q[i];
        w += k;
    }
    void mas(const Cuad &o) { for (int i = 0; i < 10; i++) a[i] += o.a[i]; w += o.w; }
    double en(double x, double y, double z) const {
        double e = a[0] * x * x + 2 * a[1] * x * y + 2 * a[2] * x * z + 2 * a[3] * x + a[4] * y * y + 2 * a[5] * y * z + 2 * a[6] * y + a[7] * z * z + 2 * a[8] * z + a[9];
        return w > 0 ? std::max(0.0, e) / w : 0;
    }
};

void simplificar(Malla &m, float error, size_t maximo, float base) {
    size_t n = m.p.size();
    std::vector<Cuad> q(n); std::vector<std::vector<uint32_t>> vt(n);
    std::vector<char> vivoT(m.t.size(), 1), vivoV(n, 1), enBase(n, 0); std::vector<uint32_t> ver(n, 0);
    for (size_t i = 0; i < n; i++) enBase[i] = m.p[i].z <= base + 1e-4f;
    // Centro en el origen de la pieza para no perder precisión.
    for (size_t i = 0; i < m.t.size(); i++) {
        auto &t = m.t[i]; V3 c = cross(m.p[t.v[1]] - m.p[t.v[0]], m.p[t.v[2]] - m.p[t.v[0]]); float l = norma(c);
        for (auto v : t.v) { vt[v].push_back(uint32_t(i)); if (l > 0) q[v].plano(c * (1 / l), m.p[t.v[0]], l); }
    }
    struct It { float e; uint32_t a, b, va, vb; bool operator<(const It &o) const { return e > o.e; } };
    std::priority_queue<It> cola;
    auto mejor = [&](uint32_t a, uint32_t b, V3 &r) {
        Cuad s = q[a]; s.mas(q[b]); V3 A = m.p[a], B = m.p[b], c[3] = {(A + B) * .5f, A, B}; double e = 1e30;
        const double *k = s.a; double x = k[0], y = k[1], z = k[2], u = k[4], v = k[5], w = k[7];
        double det = x * (u * w - v * v) - y * (y * w - v * z) + z * (y * v - u * z);
        if (std::fabs(det) > 1e-4 * s.w * s.w * s.w) {
            double p = -k[3], h = -k[6], j = -k[8];
            V3 o{float((p * (u * w - v * v) - y * (h * w - v * j) + z * (h * v - u * j)) / det),
                 float((x * (h * w - j * v) - p * (y * w - v * z) + z * (y * j - h * z)) / det),
                 float((x * (u * j - v * h) - y * (y * j - h * z) + p * (y * v - u * z)) / det)};
            V3 d = o - c[0]; float L = norma(A - B); if (dot(d, d) < L * L) { e = s.en(o.x, o.y, o.z); r = o; }
        }
        for (auto &o : c) { double g = s.en(o.x, o.y, o.z); if (g < e - 1e-12) { e = g; r = o; } }
        if (enBase[a] || enBase[b]) { r.z = base; e = s.en(r.x, r.y, r.z); } else if (r.z < base) r.z = base;
        return e;
    };
    const float lim = error * error;
    auto poner = [&](uint32_t a, uint32_t b) { V3 r; double e = mejor(a, b, r); cola.push({float(e + 1e-9 * dot(m.p[a] - m.p[b], m.p[a] - m.p[b])), a, b, ver[a], ver[b]}); };
    for (auto &t : m.t) for (int e = 0; e < 3; e++) if (t.v[e] < t.v[(e + 1) % 3]) poner(t.v[e], t.v[(e + 1) % 3]);
    size_t vivos = m.t.size(); std::vector<uint32_t> na, nb;
    auto vecinos = [&](uint32_t v, std::vector<uint32_t> &o) {
        o.clear(); for (auto f : vt[v]) for (auto x : m.t[f].v) if (x != v) o.push_back(x);
        std::sort(o.begin(), o.end()); o.erase(std::unique(o.begin(), o.end()), o.end());
    };
    while (!cola.empty()) {
        It it = cola.top(); cola.pop();
        if (it.e > lim && vivos <= maximo) break;
        if (it.e > 25 * lim) break;
        uint32_t a = it.a, b = it.b;
        if (!vivoV[a] || !vivoV[b] || ver[a] != it.va || ver[b] != it.vb) continue;
        vecinos(a, na); vecinos(b, nb);
        size_t comunes = 0; for (auto x : na) comunes += std::binary_search(nb.begin(), nb.end(), x);
        if (comunes != 2 || na.size() + nb.size() < 8) continue; // conservaría errores topológicos
        V3 r; mejor(a, b, r); bool mal = false;
        for (int l = 0; l < 2 && !mal; l++) { uint32_t v = l ? b : a, o = l ? a : b;
            for (auto f : vt[v]) { auto &t = m.t[f]; if (t.v[0] == o || t.v[1] == o || t.v[2] == o) continue;
                V3 p[3], s[3]; for (int k = 0; k < 3; k++) { p[k] = m.p[t.v[k]]; s[k] = t.v[k] == v ? r : p[k]; }
                V3 n0 = cross(p[1] - p[0], p[2] - p[0]), n1 = cross(s[1] - s[0], s[2] - s[0]); float l0 = norma(n0), l1 = norma(n1);
                V3 e0 = s[1] - s[0], e1 = s[2] - s[1], e2 = s[0] - s[2]; float mx = std::max(dot(e0, e0), std::max(dot(e1, e1), dot(e2, e2)));
                if (l1 < 0.02f * mx || dot(n0, n1) < 0.3f * l0 * l1) { mal = true; break; } } }
        if (mal) continue;
        m.p[a] = r; q[a].mas(q[b]); enBase[a] |= enBase[b]; vivoV[b] = 0; ver[a]++;
        std::vector<uint32_t> nt;
        for (auto f : vt[a]) { auto &t = m.t[f]; if (t.v[0] == b || t.v[1] == b || t.v[2] == b) { vivoT[f] = 0; vivos--; } else nt.push_back(f); }
        for (auto f : vt[b]) if (vivoT[f]) { for (auto &x : m.t[f].v) if (x == b) x = a; nt.push_back(f); }
        for (auto x : na) if (x != b) { auto &l = vt[x]; l.erase(std::remove_if(l.begin(), l.end(), [&](uint32_t f) { return !vivoT[f]; }), l.end()); }
        vt[a].swap(nt); std::vector<uint32_t>().swap(vt[b]);
        vecinos(a, na); for (auto x : na) poner(a, x);
    }
    std::vector<Tri> t; for (size_t i = 0; i < m.t.size(); i++) if (vivoT[i]) t.push_back(m.t[i]);
    m.t.swap(t); compactar(m);
}

bool valida(const Malla &m) {
    std::unordered_map<uint64_t, int> d; d.reserve(m.t.size() * 4);
    for (auto &t : m.t) for (int e = 0; e < 3; e++) if (++d[(uint64_t(t.v[e]) << 32) | t.v[(e + 1) % 3]] > 1) return false;
    for (auto &x : d) if (!d.count((x.first << 32) | (x.first >> 32))) return false;
    return !m.t.empty();
}

int32_t preparar(const float *pos, int32_t nv, const uint32_t *idx, int32_t nt, const OpMalla &op, ResMalla &res) {
    if (!pos || !idx || nv < 3 || nt < 1 || !(op.escala > 0)) return 1;
    Malla m; m.p.resize(nv); m.t.resize(nt);
    for (int i = 0; i < nv; i++) {
        V3 q{pos[3 * i] * op.escala, pos[3 * i + 1] * op.escala, pos[3 * i + 2] * op.escala};
        if (!std::isfinite(q.x) || !std::isfinite(q.y) || !std::isfinite(q.z)) return 1;
        if (op.yArriba) q = {q.x, -q.z, q.y};
        for (int k = 0; k < (op.giroX & 3); k++) q = {q.x, -q.z, q.y};
        for (int k = 0; k < (op.giroY & 3); k++) q = {q.z, q.y, -q.x};
        for (int k = 0; k < (op.giroZ & 3); k++) q = {-q.y, q.x, q.z};
        m.p[i] = q;
    }
    for (int i = 0; i < nt; i++) for (int k = 0; k < 3; k++) { if (idx[3 * i + k] >= uint32_t(nv)) return 1; m.t[i].v[k] = idx[3 * i + k]; }
    soldar(m); if (m.t.empty()) return 1;
    compactar(m); res.huecos = orientar(m);
    V3 lo, hi; caja(m.p, lo, hi); V3 d = hi - lo; float L = std::max(d.x, std::max(d.y, d.z));
    if (!(L > 0)) return 1;
    V3 centro = (lo + hi) * .5f; for (auto &q : m.p) q = q - centro; // más precisión
    lo = lo - centro;
    Rejilla g; int celdas = std::max(32, std::min(512, op.celdas ? op.celdas : 256));
    g.h = L / celdas;
    const double tope = 45e6; double tot = (d.x / g.h + 7) * (d.y / g.h + 7) * (d.z / g.h + 7);
    if (tot > tope) g.h *= float(std::cbrt(tot / tope));
    g.nx = int(d.x / g.h) + 8; g.ny = int(d.y / g.h) + 8; g.nz = int(d.z / g.h) + 8;
    g.o = lo - V3{3.37f, 3.41f, 3.29f} * g.h; // corrido para no caer justo sobre caras planas
    g.f.resize(size_t(g.nx) * g.ny * g.nz);
    campo(m, g);
    float base = -1e30f;
    if (op.corte > 0) {
        base = lo.z + std::min(op.corte, d.z * .5f);
        for (int z = 0; z < g.nz; z++) { float c = base - g.p(0, 0, z).z; for (size_t i = g.i(0, 0, z), n = i + size_t(g.nx) * g.ny; i < n; i++) g.f[i] = std::max(g.f[i], c); }
    }
    for (int z = 0; z < g.nz; z++) for (int y = 0; y < g.ny; y++) for (int x = 0; x < g.nx; x++)
        if (!x || !y || !z || x == g.nx - 1 || y == g.ny - 1 || z == g.nz - 1) g.f[g.i(x, y, z)] = g.h;
    sinContactos(g);
    Malla s = extraer(g); std::vector<float>().swap(g.f);
    if (s.t.empty()) return 2;
    if (base > -1e29f) for (auto &q : s.p) if (q.z < base + 0.02f * g.h) q.z = base;
    res.sueltos = quitarSueltos(s, op.rellenar != 0);
    if (s.t.empty()) return 2;
    static const int vueltas[4] = {0, 8, 25, 60};
    suavizar(s, vueltas[std::max(0, std::min(3, op.suavizado))], base);
    simplificar(s, 0.08f * g.h, 400000, base);
    res.hermetica = valida(s);
    caja(s.p, lo, hi); V3 mv{-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -lo.z}; for (auto &q : s.p) q = q + mv;
    res.dim[0] = hi.x - lo.x; res.dim[1] = hi.y - lo.y; res.dim[2] = hi.z - lo.z;
    res.volumen = volumen(s); res.paso = g.h;
    if (!(res.volumen > 0)) return 2;
    res.pos = (float *)std::malloc(s.p.size() * 12); res.idx = (uint32_t *)std::malloc(s.t.size() * 12);
    if (!res.pos || !res.idx) return 3;
    std::memcpy(res.pos, s.p.data(), s.p.size() * 12); std::memcpy(res.idx, s.t.data(), s.t.size() * 12);
    res.vertices = int32_t(s.p.size()); res.triangulos = int32_t(s.t.size());
    return 0;
}
} // namespace

extern "C" int32_t malla_preparar(const float *pos, int32_t nv, const uint32_t *idx, int32_t nt, const OpMalla *op, ResMalla *res) {
    if (!op || !res) return 1;
    std::memset(res, 0, sizeof *res);
    int32_t r;
    try { r = preparar(pos, nv, idx, nt, *op, *res); } catch (const std::bad_alloc &) { r = 3; } catch (...) { r = 1; }
    if (r) malla_liberar(res);
    return r;
}

extern "C" void malla_liberar(ResMalla *res) {
    if (!res) return;
    std::free(res->pos); std::free(res->idx); res->pos = nullptr; res->idx = nullptr; res->vertices = res->triangulos = 0;
}

extern "C" void malla_normales(const ResMalla *r, float *salida) {
    std::vector<V3> n(size_t(r->vertices), V3{0, 0, 0}); const V3 *p = reinterpret_cast<const V3 *>(r->pos);
    for (int i = 0; i < r->triangulos; i++) {
        const uint32_t *t = r->idx + 3 * i; V3 c = cross(p[t[1]] - p[t[0]], p[t[2]] - p[t[0]]);
        for (int k = 0; k < 3; k++) n[t[k]] = n[t[k]] + c;
    }
    for (size_t i = 0; i < n.size(); i++) { float l = norma(n[i]); V3 q = l > 0 ? n[i] * (1 / l) : V3{0, 0, 1}; std::memcpy(salida + 3 * i, &q, 12); }
}

extern "C" int32_t malla_escribir_stl(const ResMalla *r, const char *ruta) {
    if (!r || !r->pos || !r->idx) return 1;
    FILE *f = std::fopen(ruta, "wb"); if (!f) return 1;
    char cab[80] = "Relevador - unidades en milimetros"; uint32_t n = uint32_t(r->triangulos);
    bool ok = std::fwrite(cab, 80, 1, f) == 1 && std::fwrite(&n, 4, 1, f) == 1;
    std::vector<char> buf(size_t(n) * 50, 0);
    const V3 *p = reinterpret_cast<const V3 *>(r->pos);
    for (uint32_t i = 0; i < n; i++) {
        V3 v[4]; for (int k = 0; k < 3; k++) v[k + 1] = p[r->idx[3 * i + k]];
        v[0] = cross(v[2] - v[1], v[3] - v[1]); float l = norma(v[0]); v[0] = l > 0 ? v[0] * (1 / l) : V3{0, 0, 1};
        std::memcpy(&buf[size_t(i) * 50], v, 48);
    }
    ok = ok && (n == 0 || std::fwrite(buf.data(), buf.size(), 1, f) == 1);
    return (std::fclose(f) == 0 && ok) ? 0 : 1;
}
