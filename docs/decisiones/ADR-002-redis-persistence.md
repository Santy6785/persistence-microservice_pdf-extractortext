# ADR-002: Evaluación cache Redis - Microservicio Persistence

**Fecha:** 28/11/2026  
**Estado:** Aceptado  
**Microservicio:** Persistence

## Problema

Evaluar si Redis beneficia las consultas de Persistence, basado en el issue #21.

## Alternativas consideradas

| Alternativa | Descripción |
|-------------|-------------|
| **A. No incorporar Redis** | Mantener consultas directas a MongoDB con índices. |
| **B. Incorporar Redis** | Servidor Redis externo dedicado para caché de lecturas. |

## Comparación

| Criterio | No incorporar (A) | Redis (B) |
|----------|-------------------|-----------|
| Rendimiento de lecturas | ~7.1 ms (p50), <11 ms (p95) en documentos de 2 KB a 100 KB | Red adicional + serialización JSON |
| Listado paginado | 12.5 ms (p50) proyectado sin `extracted_text` | Similar o peor con salto de red |
| Complejidad operativa | Baja | Media (invalidación consistente, control de stampede, consumo de RAM) |
| Consistencia | Fuerte (directa contra MongoDB) | Requiere invalidación tras PATCH/DELETE |

## Decisión

**No incorporar Redis en Persistence.**

## Justificación

Las consultas indexadas en MongoDB (`_id` y `uq_checksum_sha256`) resuelven en ~7.1 ms (p50) y <11 ms (p95) en documentos de 2 KB a 100 KB. El ahorro neto marginal frente a un salto adicional de red TCP + serialización JSON no justifica la complejidad de invalidación consistente tras PATCH/DELETE, control de stampede ni consumo duplicado de RAM para textos de hasta 14 MB.

Además, no existe Redis externo disponible en la infraestructura actual (dependencia #56 en Orchestrator).

## Referencias

- `docs/decisiones.md` del persistence (D-6: Descarte de Caché Redis en Persistence)
- `scripts/benchmark_persistence.py` del persistence
