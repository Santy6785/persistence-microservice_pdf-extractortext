# Controles de Acceso - Microservicio Persistence

## Acceso a los endpoints

| Servicio | Acceso desde host | Acceso desde red Docker | Método de autenticación |
|----------|-------------------|-------------------------|------------------------|
| Persistence (público) | No (solo vía Orquestador) | Sí (puerto 8000) | Ninguno (red interna) |

## Endpoints

| Método | Ruta | Descripción | Acceso |
|--------|------|-------------|--------|
| `POST` | `/api/v1/documents` | Persiste un nuevo documento | Público (red interna) |
| `GET` | `/api/v1/documents/{id}` | Recupera un documento por UUID | Público (red interna) |
| `GET` | `/api/v1/documents/by-checksum/{checksum}` | Recupera un documento por hash SHA-256 | Público (red interna) |
| `GET` | `/api/v1/documents?skip=0&limit=20` | Lista paginada de documentos | Público (red interna) |
| `DELETE` | `/api/v1/documents/{id}` | Elimina un documento por UUID | Público (red interna) |
| `GET` | `/health/live` | Liveness probe | Público (red interna) |
| `GET` | `/health/ready` | Readiness probe | Público (red interna) |

## Red Docker

| Red | Propósito | Contenedores |
|-----|-----------|--------------|
| `pdf-extractortext_pdf-network` | Red externa compartida | Consul, Traefik, MongoDB, todos los microservicios |

## Recomendaciones de producción

1. Usar Docker Secrets para gestión de secretos
2. Rotar credenciales de MongoDB periódicamente
3. Restringir acceso a la red Docker solo a hosts confiables
