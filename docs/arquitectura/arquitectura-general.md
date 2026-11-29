# Arquitectura del Microservicio Persistence

## Descripción

El microservicio Persistence es responsable de almacenar de forma persistente los documentos procesados, garantizar la integridad y unicidad estricta, y consultar el texto extraído y sus metadatos asociados.

## Arquitectura

```mermaid
flowchart TD
    subgraph Internet["Internet / Clientes"]
        C[Clientes / Navegadores]
    end

    subgraph Traefik["Traefik v3.6 (Reverse Proxy + Consul Catalog)"]
        T80[Puerto 80: HTTP → HTTPS]
        T443[Puerto 443: HTTPS]
    end

    subgraph Consul["Consul Server (modo bootstrap)"]
        C8500[Puerto 8500: HTTP API]
    end

    subgraph MongoDB["MongoDB mongo:7-jammy"]
        M27017[Puerto 27017]
    end

    subgraph Backend["Microservicios (red externa compartida)"]
        O[Orchestrator :8000]
        E[Extractor :80]
        P[Persistence :8000]
        F[Frontend :80]
    end

    C -->|HTTP/HTTPS| T80
    C -->|HTTPS| T443
    T80 -->|Redirección| T443
    T443 -->|Consul Catalog| P
    O -->|HTTP directo| P
    P -->|MongoDB driver| M27017

    O <-->|Registro / Check / Deregistro| CCAT[Consul Catalog]
    P <-->|Registro / Check / Deregistro| CCAT

    style Traefik fill:#008FFF,stroke:#333,stroke-width:2px
    style Consul fill:#000000,stroke:#333,stroke-width:2px,color:#FFF
    style Backend fill:#BBB,stroke:#333,stroke-width:2px
```

## Puertos internos

| Puerto | Protocolo | Uso |
|--------|-----------|-----|
| 8000 | TCP | HTTP API del Persistence |

## Variables de entorno

| Variable | Descripción | Valor por defecto | Secreto |
|----------|-------------|-------------------|---------|
| `APP_ENV` | Entorno de ejecución (`development`, `production`, `test`) | `development` | No |
| `APP_PORT` | Puerto de escucha HTTP | `8000` | No |
| `APP_HOST` | Host de enlace | `0.0.0.0` | No |
| `LOG_LEVEL` | Nivel de logs | `info` | No |
| `MAX_PAYLOAD_SIZE_BYTES` | Límite máximo de payload aceptado | `14680064` | No |
| `MONGODB_URI` | Cadena de conexión a MongoDB (obligatoria) | *requerido* | Sí |
| `MONGODB_DB` | Nombre de la base de datos | `persistence_db` | No |
| `MONGODB_COLLECTION` | Nombre de la colección | `documents` | No |
| `CONSUL_HTTP_ADDR` | Dirección HTTP de Consul | `consul:8500` | No |
| `CONSUL_HTTP_TOKEN` | Token para operaciones de registro/desregistro | (vacío) | Sí |
| `SERVICE_NAME` | Nombre del servicio en Consul | `persistence` | No |
| `SERVICE_PORT` | Puerto interno del contenedor | `8000` | No |
| `SERVICE_HEALTH_PATH` | Path del endpoint de health | `/health/ready` | No |
