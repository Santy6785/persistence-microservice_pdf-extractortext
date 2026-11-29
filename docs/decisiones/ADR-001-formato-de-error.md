# ADR-001: Formato de error - Microservicio Persistence

**Fecha:** 28/11/2026  
**Estado:** Aceptado  
**Microservicio:** Persistence

## Problema

El microservicio Persistence necesitaba un formato de error consistente para todas sus respuestas de error HTTP (4xx y 5xx).

## Decisión

Se adoptó un formato de error uniforme basado en JSON:

```json
{
  "error": {
    "code": "STRING_IDENTIFIER",
    "message": "Descripción legible",
    "details": {},
    "request_id": "uuid",
    "timestamp": "2026-11-27T00:00:00Z"
  }
}
```

## Códigos de error comunes

| Código | Código de error | Descripción |
|--------|----------------|-------------|
| `404` | `DOCUMENT_NOT_FOUND` / `NOT_FOUND` | Recurso o ruta no encontrada |
| `409` | `DOCUMENT_ALREADY_EXISTS` | Intento de registrar un checksum duplicado |
| `413` | `PAYLOAD_TOO_LARGE` | Petición rechazada si excede los 14 MB |
| `422` | `VALIDATION_ERROR` | Violación de validación (body incompleto, campos desconocidos) |
| `503` | `SERVICE_UNAVAILABLE` | Fallo de infraestructura de persistencia (MongoDB caído) |
| `500` | `INTERNAL_SERVER_ERROR` | Excepción inesperada no controlada |

## Justificación

El formato uniforme permite a los clientes del Orquestador manejar errores de manera consistente sin tener que parsear diferentes formatos de error por endpoint.

## Referencias

- `docs/api-contract.md` - Contratos de API del microservicio Persistence
