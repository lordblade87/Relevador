// Motor de malla de Relevador: deja un escaneo listo para imprimir en 3D.
#ifndef RELEVADOR_MALLA_H
#define RELEVADOR_MALLA_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float escala;        // unidades de entrada -> mm
    int32_t yArriba;     // 1 si el modelo viene con Y hacia arriba
    int32_t giroX, giroY, giroZ; // cuartos de vuelta, en ese orden
    float corte;         // mm que se recortan abajo para dejar base plana (0 = no)
    int32_t suavizado;   // 0 a 3
    int32_t celdas;      // resolución a lo largo del lado mayor (0 = 256)
    int32_t rellenar;    // 1: tapa huecos y descarta cavidades internas
} OpMalla;

typedef struct {
    float *pos;          // xyz por vértice, en mm, apoyado en z = 0
    uint32_t *idx;       // 3 por triángulo
    int32_t vertices, triangulos;
    float dim[3];        // mm
    double volumen;      // mm3
    float paso;          // tamaño de detalle en mm
    int32_t hermetica;   // 1 si es cerrada y sin errores
    int32_t huecos;      // huecos que traía el original
    int32_t sueltos;     // pedazos sueltos descartados
} ResMalla;

// 0 = bien, 1 = entrada vacía o inválida, 2 = no quedó volumen, 3 = falta memoria
int32_t malla_preparar(const float *pos, int32_t vertices, const uint32_t *idx, int32_t triangulos,
                       const OpMalla *op, ResMalla *res);
void malla_liberar(ResMalla *res);
void malla_normales(const ResMalla *res, float *salida); // 3 por vértice
int32_t malla_escribir_stl(const ResMalla *res, const char *ruta);

#ifdef __cplusplus
}
#endif
#endif
