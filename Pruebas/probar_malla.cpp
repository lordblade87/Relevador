// Prueba el motor de malla. Uso: c++ -O2 -std=c++17 -pthread Pruebas/probar_malla.cpp App/Malla/malla.cpp -o p && ./p
#include "../App/Malla/malla.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>
struct M { std::vector<float> p; std::vector<uint32_t> t; };
static void pedir(bool ok, const char *q) { if (!ok) { std::printf("FALLA: %s\n", q); std::exit(1); } }
// Caja subdividida; se puede dejar sin fondo y con agujeros.
static M caja(float a, float b, float c, int n, bool fondo, int agujero) {
    M m; int k = 0;
    for (int e = 0; e < 3; e++) for (int s = 0; s < 2; s++) {
        if (e == 2 && s == 0 && !fondo) continue;
        float d[3] = {a, b, c}; int u = (e + 1) % 3, v = (e + 2) % 3; uint32_t o = uint32_t(m.p.size() / 3);
        for (int i = 0; i <= n; i++) for (int j = 0; j <= n; j++) {
            float q[3]; q[e] = s * d[e]; q[u] = d[u] * i / n; q[v] = d[v] * j / n; m.p.insert(m.p.end(), q, q + 3);
        }
        for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) {
            if (agujero && ++k % agujero == 0) continue;
            uint32_t w = o + i * (n + 1) + j, x = w + n + 1, y = x + 1, z = w + 1;
            if (s) m.t.insert(m.t.end(), {w, x, y, w, y, z}); else m.t.insert(m.t.end(), {w, y, x, w, z, y});
        }
    }
    return m;
}
static ResMalla correr(const M &m, OpMalla o, const char *q, bool bien = true) {
    ResMalla r; int e = malla_preparar(m.p.data(), int(m.p.size() / 3), m.t.data(), int(m.t.size() / 3), &o, &r);
    if (bien) { pedir(e == 0, q); pedir(r.hermetica, q); } else pedir(e != 0, q);
    std::printf("%-22s %d triangulos  %.2f x %.2f x %.2f mm  %.2f cm3  huecos %d\n", q, r.triangulos, r.dim[0], r.dim[1], r.dim[2], r.volumen / 1000, r.huecos);
    return r;
}
int main() {
    OpMalla o{1, 0, 0, 0, 0, 0, 0, 128, 1};
    ResMalla r = correr(caja(100, 60, 40, 20, true, 0), o, "caja");
    pedir(std::fabs(r.volumen - 240000) < 1500 && std::fabs(r.dim[2] - 40) < .1 && r.huecos == 0, "medidas de la caja");
    pedir(malla_escribir_stl(&r, "/tmp/caja.stl") == 0, "escribir STL"); malla_liberar(&r);
    r = correr(caja(100, 60, 40, 20, false, 0), o, "sin fondo"); pedir(r.huecos == 1 && std::fabs(r.volumen - 240000) < 4000, "tapar el fondo"); malla_liberar(&r);
    o.corte = 1; r = correr(caja(100, 60, 40, 20, false, 37), o, "rota, con base plana"); pedir(std::fabs(r.dim[2] - 39) < .1, "corte de base");
    int base = 0; for (int i = 0; i < r.vertices; i++) base += r.pos[3 * i + 2] == 0; pedir(base >= 4, "base apoyada"); malla_liberar(&r);
    o = {1000, 1, 0, 0, 0, 0, 1, 128, 1}; r = correr(caja(.1f, .04f, .06f, 20, true, 0), o, "metros, Y arriba"); pedir(std::fabs(r.dim[2] - 40) < .4, "cambio de ejes"); malla_liberar(&r);
    o.giroX = 1; r = correr(caja(.1f, .04f, .06f, 20, true, 0), o, "girada"); pedir(std::fabs(r.dim[2] - 60) < .5, "giro"); malla_liberar(&r);
    M v; correr(v, o, "vacia", false);
    M mala = caja(1, 1, 1, 2, true, 0); mala.t[0] = 99999; correr(mala, o, "indice invalido", false);
    M nan = caja(1, 1, 1, 2, true, 0); nan.p[0] = NAN; correr(nan, o, "dato invalido", false);
    std::printf("Malla OK\n");
}
