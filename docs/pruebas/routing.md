# Pruebas de Routing - Microservicio Persistence

## Estado: No expuesto públicamente

El microservicio Persistence **no se expone públicamente** vía Traefik (`traefik.enable=false`). Solo se registra en Consul para discovery interno. El Orquestador llama a Persistence directamente vía HTTP (`http://persistence:8000`).

## Endpoints internos

| Método | Ruta | Descripción | Acceso |
|--------|------|-------------|--------|
| `POST` | `/api/v1/documents` | Persiste un nuevo documento | Público (red interna) |
| `GET` | `/api/v1/documents/{id}` | Recupera un documento por UUID | Público (red interna) |
| `GET` | `/api/v1/documents/by-checksum/{checksum}` | Recupera un documento por hash SHA-256 | Público (red interna) |
| `GET` | `/api/v1/documents?skip=0&limit=20` | Lista paginada de documentos | Público (red interna) |
| `DELETE` | `/api/v1/documents/{id}` | Elimina un documento por UUID | Público (red interna) |
| `GET` | `/health/live` | Liveness probe | Público (red interna) |
| `GET` | `/health/ready` | Readiness probe | Público (red interna) |

## Pruebas NO ejecutadas

| Prueba | Estado | Motivo |
|--------|--------|--------|
| Balanceo de carga entre múltiples instancias | ❌ No ejecutado | Requiere múltiples réplicas en ejecución |
| Routing tras eliminación de instancia | ❌ No ejecutado | Requiere detener instancia |
| Routing tras reinicio de instancia | ❌ No ejecutado | Requiere detener instancia |
