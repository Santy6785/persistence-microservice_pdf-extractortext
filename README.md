# Microservicio de Persistencia (`persistence`)

Microservicio backend del sistema de extracción de texto de PDFs responsable exclusivamente de **persistir de forma durable, garantizar la integridad y unicidad estricta, y consultar el texto extraído y sus metadatos asociados**.

---

## 1. Stack Tecnológico

- **Lenguaje:** Python 3.13+
- **Framework Web:** FastAPI (asíncrono, ASGI)
- **Gestor de Paquetes y Entorno:** `uv`
- **Base de Datos:** MongoDB 7
- **ORM / Driver:** PyMongo async (`AsyncMongoClient`)
- **Validación y Serialización:** Pydantic v2 (con `extra="forbid"`)
- **Configuración:** `pydantic-settings`
- **Testing:** Pytest, `pytest-asyncio`, `httpx`, `testcontainers`
- **Linter y Formateador:** Ruff
- **Contenedores:** Docker multi-stage (usuario no-root `appuser`)

---

## 2. Arquitectura del Proyecto

El microservicio aplica **Clean Architecture** estructurada por capas con dependencias unidireccionales:

```text
app/
├── domain/                  # Capa de Dominio pura (cero dependencias externas)
│   ├── models.py            # Entidad canónica Document (dataclass)
│   ├── repositories.py      # Interfaz abstracta DocumentRepository (ABC)
│   └── exceptions.py        # Única fuente de verdad de excepciones de negocio
├── application/             # Capa de Aplicación (casos de uso)
│   ├── dtos.py              # DTOs de entrada y salida
│   └── document_service.py  # Orquestación de reglas de negocio y UUID v4
├── infrastructure/          # Capa de Infraestructura técnica
│   ├── database/            # Conexión asíncrona a MongoDB (PyMongo async)
│   └── repositories/        # Implementaciones: MongoDocumentRepository y InMemoryDocumentRepository
└── api/                     # Capa de Presentación HTTP (FastAPI)
    ├── middlewares.py       # RequestIdMiddleware y RequestSizeLimitMiddleware (413 temprano)
    ├── error_handlers.py    # Formato uniforme de error para todo el servicio
    ├── dependencies.py      # Inyección de dependencias
    ├── schemas.py           # Esquemas Pydantic v2 de entrada y salida
    └── v1/                  # Endpoints versionados (/api/v1/documents)
```

---

## 3. Configuración del Entorno

Copiar el archivo de plantilla `.env.example` a `.env`:

```bash
cp .env.example .env
```

Variables disponibles:
| Variable | Descripción | Valor por defecto |
| :--- | :--- | :--- |
| `APP_ENV` | Entorno de ejecución (`development`, `production`, `test`) | `development` |
| `APP_PORT` | Puerto de escucha HTTP | `8000` |
| `APP_HOST` | Host de enlace | `0.0.0.0` |
| `LOG_LEVEL` | Nivel de logs | `INFO` |
| `MAX_PAYLOAD_SIZE_BYTES` | Límite máximo de payload aceptado | `14680064` (14 MB; margen bajo el límite BSON de 16 MB de MongoDB) |
| `MONGODB_URI` | Cadena de conexión a MongoDB (obligatoria, sin valor por defecto; definir en `.env`) | — |
| `MONGODB_DB` | Nombre de la base de datos | `persistence_db` |
| `MONGODB_COLLECTION` | Nombre de la colección | `documents` |
| `MONGODB_SERVER_SELECTION_TIMEOUT_MS` | Timeout de selección de servidor (ms) | `5000` |
| `MONGODB_CONNECT_TIMEOUT_MS` | Timeout de conexión (ms) | `5000` |
| `MONGODB_SOCKET_TIMEOUT_MS` | Timeout de socket (ms) | `20000` |
| `MONGODB_OPERATION_TIMEOUT_MS` | Timeout máximo de cada operación de datos contra MongoDB (ms). Debe ser mayor que `MONGODB_SERVER_SELECTION_TIMEOUT_MS` | `10000` |
| `MONGODB_PING_TIMEOUT_MS` | Timeout corto (ms) para el ping de MongoDB en el endpoint `/metrics` | `2000` |

### Valores permitidos para `LOG_LEVEL`

`LOG_LEVEL` acepta los siguientes valores (sin distinguir mayúsculas/minúsculas). El valor `warn` se normaliza automáticamente a `WARNING`. Cualquier otro valor es rechazado con un mensaje de error claro que nombra a la variable.

| Valor | Nivel interno | Descripción |
| :--- | :--- | :--- |
| `debug` | `DEBUG` | Todo: incluye líneas de `/health/*` y `/metrics` |
| `info` | `INFO` | Por defecto: una línea por petición HTTP (message=`http_request`) y eventos de negocio |
| `warn` | `WARNING` | Solo `WARNING` y `ERROR` |
| `error` | `ERROR` | Solo `ERROR` |

**Ejemplo:**
```bash
LOG_LEVEL=error   # solo líneas de error en persistence.events, uvicorn y uvicorn.error
LOG_LEVEL=debug   # incluye /health/* y /metrics en DEBUG
```

Es recomendable usar `error` en producción para evitar ruido en los logs, y `debug` solo durante diagnóstico.

### Esquema de logs estructurados

Todos los logs se emiten como una sola línea JSON por `stdout` con el esquema base:

```json
{
  "timestamp": "2026-11-09T14:56:32.235+00:00",
  "level": "INFO",
  "service": "persistence",
  "request_id": "f47ac10b-58cc-4372-a567-0e02b2c3d479",
  "message": "http_request"
}
```

Campos adicionales según el tipo de evento:

| Campo | Tipo | Presente en | Descripción |
| :--- | :--- | :--- | :--- |
| `message` | string | todo | Tipo de evento: `http_request`, `document_created`, `document_conflict`, `document_updated`, `document_deleted` |
| `level` | string | todo | `DEBUG`, `INFO`, `WARNING`, `ERROR` |
| `service` | string | todo | Siempre `"persistence"` |
| `request_id` | string | todo | ID de correlación de la petición |
| `method` | string | `http_request` | Método HTTP (`GET`, `POST`, `PATCH`, `DELETE`) |
| `path` | string | `http_request` | Ruta sin query string (ej. `/api/v1/documents`) |
| `status` | int | `http_request` | Código de estado HTTP (incluye `413`, `500` en excepciones) |
| `duration_s` | float | `http_request` | Duración de la petición en segundos |
| `document_id` | string | eventos de negocio | UUID del documento |
| `checksum` | string | eventos de negocio | Checksum SHA-256 (64 chars, minúsculas) |
| `filename` | string | eventos de negocio | Nombre del archivo |
| `text_length` | int | eventos de negocio | Longitud del texto extraído (sin exponer el contenido) |

**Reglas de negocio del logging:**
- Un evento de negocio (`document_created`, etc.) fuera de un contexto de petición **no** lleva `method` ni `path`.
- `/health/*` y `/metrics` se loguean en `DEBUG`; el resto de rutas en `INFO`.
- Una petición sin respuesta (excepción no controlada) se loguea con `status=500` y se relanza.
- `uvicorn.access` está desactivado: `RequestLogMiddleware` ya emite una línea estructurada por petición, evitando duplicados.
- Nunca se loguean `extracted_text`, cabeceras, query string, cuerpo de la petición ni texto de excepciones.

---

## 4. Instalación y Ejecución

### Prerrequisitos
Tener instalado [`uv`](https://docs.astral.sh/uv/):
```bash
# Windows (PowerShell)
powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
```

### Sincronización del entorno
```bash
uv sync
```

### Ejecutar en modo desarrollo
```bash
uv run uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

### Ejecución con Docker
```bash
# Construir imagen multi-stage
docker build -t persistence:latest .

# Ejecutar contenedor
docker run -p 8000:8000 --env-file .env persistence:latest
# Nota: el `-p` aplica solo a `docker run` suelto; con `docker compose` el servicio no se publica en el host (solo `expose`).
```

Al iniciar el contenedor, la aplicación crea los índices de MongoDB requeridos (checksum_sha256 único, y orden created_at/_id) antes de recibir tráfico. Si falla la creación de índices, el contenedor no inicia el servicio.

### Entorno de desarrollo con Docker Compose
Desde el directorio `persistence`, copiar `.env.example` a `.env` y reemplazar `MONGODB_ROOT_PASSWORD` por una contraseña local:

```bash
cp .env.example .env
docker compose up -d --build
docker compose ps
```

Compose levanta MongoDB 7 con un volumen persistente y espera su healthcheck (ping) antes de iniciar `persistence`. El servicio `persistence` expone el puerto `8000` mediante `expose`; **no se publica en el host** (el compose no define `ports`). MongoDB no se publica en el host. Las credenciales de Mongo solo viajan por variables de entorno, nunca se escriben en el repositorio.

---

## 5. Estrategia y Ejecución de Pruebas

Toda la lógica fue construida siguiendo **TDD estricto**:
- **Tests unitarios:** Pruebas puras de dominio, configuración y casos de uso con repositorio en memoria.
- **Tests de contrato:** Batería compartida (`test_repository_contract.py`) ejecutada de manera idéntica contra `InMemoryDocumentRepository` y `MongoDocumentRepository`.
- **Tests de integración:** Utilizan `testcontainers[mongodb]` para levantar un contenedor efímero de MongoDB 7 y verificar constraints reales (índice único de checksum), concurrencia con `asyncio.gather` y creación de índices en el arranque. Se saltan automáticamente si Docker no está activo.
- **Tests HTTP:** Validación de contratos, middlewares, códigos de estado y manejo uniforme de errores.

### Comandos de prueba con `uv`

```bash
# 1. Ejecutar toda la suite de tests (65 tests)
uv run pytest -v

# 2. Ejecutar únicamente tests rápidos (sin base de datos real)
uv run pytest -m "not integration"

# 3. Ejecutar tests de integración contra MongoDB real (requiere Docker)
uv run pytest -m "integration"

# 4. Chequeo de calidad y formato con Ruff
uv run ruff check .
```

---

## 6. Contratos de la API HTTP (v1)

### Formato Uniforme de Error
Todas las respuestas de error (`4xx` y `5xx`) responden con la siguiente estructura:
```json
{
  "error": {
    "code": "STRING_IDENTIFIER",
    "message": "Descripción legible del error",
    "details": {},
    "request_id": "f47ac10b-58cc-4372-a567-0e02b2c3d479",
    "timestamp": "2026-10-19T20:00:00Z"
  }
}
```
*(Nota: Los endpoints `/health/live` y `/health/ready` son la única excepción a este formato).*

### Resumen de Endpoints

| Método | Ruta | Código éxito | Descripción |
| :--- | :--- | :---: | :--- |
| `POST` | `/api/v1/documents` | `201 Created` | Persiste un nuevo documento. Normaliza `checksum_sha256` a minúsculas. Devuelve header `Location`. |
| `GET` | `/api/v1/documents/{id}` | `200 OK` | Recupera el documento y texto completo por UUID. |
| `GET` | `/api/v1/documents/by-checksum/{checksum}` | `200 OK` | Recupera el documento por hash SHA-256. |
| `GET` | `/api/v1/documents?skip=0&limit=20` | `200 OK` | Lista paginada determinista (`created_at DESC, id ASC`). **Excluye** `extracted_text`. |
| `DELETE`| `/api/v1/documents/{id}` | `204 No Content` | Elimina el documento por UUID. |
| `GET` | `/health/live` | `200 OK` | Liveness probe: confirma proceso vivo (`{"status": "alive"}`). |
| `GET` | `/health/ready` | `200 OK` / `503` | Readiness probe: verifica conexión activa a MongoDB (`ping`). |

### Códigos de Error Principales
- `404 Not Found` (`DOCUMENT_NOT_FOUND` / `NOT_FOUND`): Recurso o ruta no encontrada.
- `409 Conflict` (`DOCUMENT_ALREADY_EXISTS`): Intento de registrar un checksum duplicado. Devuelve `existing_id`. **Nunca** expone `extracted_text`.
- `413 Payload Too Large` (`PAYLOAD_TOO_LARGE`): Petición rechazada si excede los 14 MB (configurable vía `MAX_PAYLOAD_SIZE_BYTES`), o si el documento BSON superaría el límite de 16 MB de MongoDB. Nunca expone `extracted_text`.
- `422 Unprocessable Entity` (`VALIDATION_ERROR`): Violación de validación (body incompleto, campos desconocidos por `extra="forbid"`, query inválida como `limit=0` o `limit>100`).
- `503 Service Unavailable` (`SERVICE_UNAVAILABLE`): fallo de infraestructura de persistencia (MongoDB caído o una operación de datos superó `MONGODB_OPERATION_TIMEOUT_MS`), capturado sin exponer secretos ni `extracted_text`.
- `500 Internal Server Error` (`INTERNAL_SERVER_ERROR`): excepción inesperada no controlada.

### Endpoint de diagnóstico `GET /trace`

Devuelve la última petición y respuesta capturadas por el middleware de trazado (cuerpo y cabeceras con `extracted_text`, `Authorization` y `Cookie` redactados).

- Cada réplica del servicio guarda **su propia** última petición en memoria; no hay compartición entre réplicas.
- `/trace` **no tiene autenticación propia**: se asume que solo es accesible desde la red interna.
- Sin petición previa devuelve `404` con formato de error uniforme.

### Endpoint de métricas `GET /metrics`

Expone las métricas del microservicio en formato de texto de Prometheus
(`text/plain; version=0.0.4`), escrito a mano sin `prometheus_client`.

- Cada réplica del servicio mantiene **sus propios contadores en memoria**; no hay compartición entre réplicas.
- `/metrics` **no tiene autenticación propia**: se asume que solo es accesible desde la red interna. Traefik no debe enrutar `/metrics` al exterior.
- Siempre devuelve `200`, incluso si MongoDB no responde (`mongodb_up 0`).
- El ping a MongoDB usa un timeout corto configurable (`MONGODB_PING_TIMEOUT_MS`, default 2000 ms).

---

## 7. Decisiones Técnicas y Pendientes con el Equipo

1. **Invocador de `persistence`:** Se asume que el **orquestador** es quien invoca a este microservicio tras recibir los datos extraídos del servicio `extractor`.
2. **Checksum SHA-256:** Calculado por el extractor a partir del stream binario del PDF. `persistence` confía en el valor recibido, lo normaliza a minúsculas y garantiza unicidad estricta atómica en base de datos.
3. **Identificador del Documento:** Generado como UUID v4 por `persistence` en el momento de la inserción.
4. **Política ante Duplicados:** `persistence` responde `409 Conflict` con el ID existente. El orquestador decide si devuelve el documento al usuario o informa la colisión.
5. **Inmutabilidad del Texto:** El texto extraído es estrictamente de solo lectura una vez guardado (WORM: *write-once, read-many*).
6. **Operación `PATCH`:** Se acordó diferir la actualización parcial de metadatos a la versión **v1.1**, manteniendo el MVP limpio e inmutable.
7. **Política de Borrado:** Implementado borrado físico (hard delete) en v1. Si el equipo requiere auditoría o GDPR detallado, se evaluará soft-delete (`deleted_at`) en v1.1.

---

## 8. Acceso desde otros servicios

Desde otros servicios de la red `pdf-extractortext_pdf-network`, el microservicio `persistence` se alcanza por su alias DNS (el nombre del servicio en Compose):

- **URL interna:** `http://persistence:8000`
- **Red:** `pdf-extractortext_pdf-network` (externa; debe existir antes de ejecutar `docker compose up`).
- **Publicación de puertos:** el servicio solo declara `expose: ["8000"]`; **no se publica en el host** salvo que se agregue `ports` al servicio `persistence` en `docker-compose.yml`.

### Verificación de conectividad

Desde cualquier contenedor de la misma red, por ejemplo con `curlimages/curl`:

```bash
docker run --rm --network pdf-extractortext_pdf-network curlimages/curl -s -o /dev/null -w "%{http_code}" http://persistence:8000/health/ready
```

Respuesta esperada: `200` si MongoDB responde; `503` si MongoDB no responde o no está listo.

### Advertencia

El puerto `8000` está fijo tanto en `docker-compose.yml` (`expose`) como en el healthcheck del servicio (`http://127.0.0.1:8000/health/ready`). Si se cambia `APP_PORT`, hay que actualizar ambos lugares **y** la URL interna (`http://persistence:<nuevo-puerto>`).

## Seguridad y Auditoria de Dependencias
- Pipeline automatizado en .github/workflows/security-audit.yml (pip-audit + SBOM CycloneDX, Anchore Grype con reporte SARIF/JSON y umbral bloqueante high en .grype.yaml, y Gitleaks).
- Guia de ejecucion local y registro de remediaciones en docs/seguridad-auditoria.md.
### Rendimiento y política de caché

- **Índices activos en MongoDB:** El servicio garantiza lecturas en tiempo sub-10 ms mediante el índice primario `_id`, el índice único `uq_checksum_sha256` y el índice compuesto `ix_created_at_id` (con proyección excluyente de `extracted_text` en listados).
- **Evaluación de Redis (`ADR-002` / Issue `#21`):** Tras ejecutar el benchmark reproducible (`uv run python scripts/benchmark_persistence.py`), se decidió **no incorporar Redis** porque MongoDB indexado ofrece `p50 ~ 7.1 ms` en lookups por ID/checksum y agregar caché distribuida introduciría complejidad de invalidación tras `PATCH`/`DELETE` y duplicación de memoria para documentos de hasta 14 MB sin beneficio neto.
﻿# Microservicio de Persistencia (`persistence`)

Microservicio backend del sistema de extracción de texto de PDFs responsable exclusivamente de **persistir de forma durable, garantizar la integridad y unicidad estricta, y consultar el texto extraído y sus metadatos asociados**.

---

## 1. Stack Tecnológico

- **Lenguaje:** Python 3.13+
- **Framework Web:** FastAPI (asíncrono, ASGI)
- **Gestor de Paquetes y Entorno:** `uv`
- **Base de Datos:** MongoDB 7
- **ORM / Driver:** PyMongo async (`AsyncMongoClient`)
- **Validación y Serialización:** Pydantic v2 (con `extra="forbid"`)
- **Configuración:** `pydantic-settings`
- **Testing:** Pytest, `pytest-asyncio`, `httpx`, `testcontainers`
- **Linter y Formateador:** Ruff
- **Contenedores:** Docker multi-stage (usuario no-root `appuser`)

---

## 2. Arquitectura del Proyecto

El microservicio aplica **Clean Architecture** estructurada por capas con dependencias unidireccionales:

```text
app/
├── domain/                  # Capa de Dominio pura (cero dependencias externas)
│   ├── models.py            # Entidad canónica Document (dataclass)
│   ├── repositories.py      # Interfaz abstracta DocumentRepository (ABC)
│   └── exceptions.py        # Única fuente de verdad de excepciones de negocio
├── application/             # Capa de Aplicación (casos de uso)
│   ├── dtos.py              # DTOs de entrada y salida
│   └── document_service.py  # Orquestación de reglas de negocio y UUID v4
├── infrastructure/          # Capa de Infraestructura técnica
│   ├── database/            # Conexión asíncrona a MongoDB (PyMongo async)
│   └── repositories/        # Implementaciones: MongoDocumentRepository y InMemoryDocumentRepository
└── api/                     # Capa de Presentación HTTP (FastAPI)
    ├── middlewares.py       # RequestIdMiddleware y RequestSizeLimitMiddleware (413 temprano)
    ├── error_handlers.py    # Formato uniforme de error para todo el servicio
    ├── dependencies.py      # Inyección de dependencias
    ├── schemas.py           # Esquemas Pydantic v2 de entrada y salida
    └── v1/                  # Endpoints versionados (/api/v1/documents)
```

---

## 3. Configuración del Entorno

Copiar el archivo de plantilla `.env.example` a `.env`:

```bash
cp .env.example .env
```

Variables disponibles:
| Variable | Descripción | Valor por defecto |
| :--- | :--- | :--- |
| `APP_ENV` | Entorno de ejecución (`development`, `production`, `test`) | `development` |
| `APP_PORT` | Puerto de escucha HTTP | `8000` |
| `APP_HOST` | Host de enlace | `0.0.0.0` |
| `LOG_LEVEL` | Nivel de logs | `INFO` |
| `MAX_PAYLOAD_SIZE_BYTES` | Límite máximo de payload aceptado | `14680064` (14 MB; margen bajo el límite BSON de 16 MB de MongoDB) |
| `MONGODB_URI` | Cadena de conexión a MongoDB (obligatoria, sin valor por defecto; definir en `.env`) | — |
| `MONGODB_DB` | Nombre de la base de datos | `persistence_db` |
| `MONGODB_COLLECTION` | Nombre de la colección | `documents` |
| `MONGODB_SERVER_SELECTION_TIMEOUT_MS` | Timeout de selección de servidor (ms) | `5000` |
| `MONGODB_CONNECT_TIMEOUT_MS` | Timeout de conexión (ms) | `5000` |
| `MONGODB_SOCKET_TIMEOUT_MS` | Timeout de socket (ms) | `20000` |
| `MONGODB_OPERATION_TIMEOUT_MS` | Timeout máximo de cada operación de datos contra MongoDB (ms). Debe ser mayor que `MONGODB_SERVER_SELECTION_TIMEOUT_MS` | `10000` |
| MONGODB_PING_TIMEOUT_MS | Timeout corto (ms) para el ping de MongoDB en /health/ready, pre-checks de operaciones y /metrics | 2000 |
| TRACE_MAX_BODY_BYTES | Tope máximo (bytes) de cuerpo retenido por /trace | 1048576 (1 MB) |

### Valores permitidos para `LOG_LEVEL`

`LOG_LEVEL` acepta los siguientes valores (sin distinguir mayúsculas/minúsculas). El valor `warn` se normaliza automáticamente a `WARNING`. Cualquier otro valor es rechazado con un mensaje de error claro que nombra a la variable.

| Valor | Nivel interno | Descripción |
| :--- | :--- | :--- |
| `debug` | `DEBUG` | Todo: incluye líneas de `/health/*` y `/metrics` |
| `info` | `INFO` | Por defecto: una línea por petición HTTP (message=`http_request`) y eventos de negocio |
| `warn` | `WARNING` | Solo `WARNING` y `ERROR` |
| `error` | `ERROR` | Solo `ERROR` |

**Ejemplo:**
```bash
LOG_LEVEL=error   # solo líneas de error en persistence.events, uvicorn y uvicorn.error
LOG_LEVEL=debug   # incluye /health/* y /metrics en DEBUG
```

Es recomendable usar `error` en producción para evitar ruido en los logs, y `debug` solo durante diagnóstico.

### Esquema de logs estructurados

Todos los logs se emiten como una sola línea JSON por `stdout` con el esquema base:

```json
{
  "timestamp": "2026-11-09T14:56:32.235+00:00",
  "level": "INFO",
  "service": "persistence",
  "request_id": "f47ac10b-58cc-4372-a567-0e02b2c3d479",
  "message": "http_request"
}
```

Campos adicionales según el tipo de evento:

| Campo | Tipo | Presente en | Descripción |
| :--- | :--- | :--- | :--- |
| `message` | string | todo | Tipo de evento: `http_request`, `document_created`, `document_conflict`, `document_updated`, `document_deleted` |
| `level` | string | todo | `DEBUG`, `INFO`, `WARNING`, `ERROR` |
| `service` | string | todo | Siempre `"persistence"` |
| `request_id` | string | todo | ID de correlación de la petición |
| `method` | string | `http_request` | Método HTTP (`GET`, `POST`, `PATCH`, `DELETE`) |
| `path` | string | `http_request` | Ruta sin query string (ej. `/api/v1/documents`) |
| `status` | int | `http_request` | Código de estado HTTP (incluye `413`, `500` en excepciones) |
| `duration_s` | float | `http_request` | Duración de la petición en segundos |
| `document_id` | string | eventos de negocio | UUID del documento |
| `checksum` | string | eventos de negocio | Checksum SHA-256 (64 chars, minúsculas) |
| `filename` | string | eventos de negocio | Nombre del archivo |
| `text_length` | int | eventos de negocio | Longitud del texto extraído (sin exponer el contenido) |

**Reglas de negocio del logging:**
- Un evento de negocio (`document_created`, etc.) fuera de un contexto de petición **no** lleva `method` ni `path`.
- `/health/*` y `/metrics` se loguean en `DEBUG`; el resto de rutas en `INFO`.
- Una petición sin respuesta (excepción no controlada) se loguea con `status=500` y se relanza.
- `uvicorn.access` está desactivado: `RequestLogMiddleware` ya emite una línea estructurada por petición, evitando duplicados.
- Nunca se loguean `extracted_text`, cabeceras, query string, cuerpo de la petición ni texto de excepciones.

---

## 4. Instalación y Ejecución

### Prerrequisitos
Tener instalado [`uv`](https://docs.astral.sh/uv/):
```bash
# Windows (PowerShell)
powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
```

### Sincronización del entorno
```bash
uv sync
```

### Ejecutar en modo desarrollo
```bash
uv run uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

### Ejecución con Docker
```bash
# Construir imagen multi-stage
docker build -t persistence:latest .

# Ejecutar contenedor
docker run -p 8000:8000 --env-file .env persistence:latest
# Nota: el `-p` aplica solo a `docker run` suelto; con `docker compose` el servicio no se publica en el host (solo `expose`).
```

Al iniciar el contenedor, la aplicación crea los índices de MongoDB requeridos (checksum_sha256 único, y orden created_at/_id) antes de recibir tráfico. Si falla la creación de índices, el contenedor no inicia el servicio.

### Entorno de desarrollo con Docker Compose
Desde el directorio `persistence`, copiar `.env.example` a `.env` y reemplazar `MONGODB_ROOT_PASSWORD` por una contraseña local:

```bash
cp .env.example .env
docker compose up -d --build
docker compose ps
```

Compose levanta MongoDB 7 con un volumen persistente y espera su healthcheck (ping) antes de iniciar `persistence`. El servicio `persistence` expone el puerto `8000` mediante `expose`; **no se publica en el host** (el compose no define `ports`). MongoDB no se publica en el host. Las credenciales de Mongo solo viajan por variables de entorno, nunca se escriben en el repositorio.

---

## 5. Estrategia y Ejecución de Pruebas

Toda la lógica fue construida siguiendo **TDD estricto**:
- **Tests unitarios:** Pruebas puras de dominio, configuración y casos de uso con repositorio en memoria.
- **Tests de contrato:** Batería compartida (`test_repository_contract.py`) ejecutada de manera idéntica contra `InMemoryDocumentRepository` y `MongoDocumentRepository`.
- **Tests de integración:** Utilizan `testcontainers[mongodb]` para levantar un contenedor efímero de MongoDB 7 y verificar constraints reales (índice único de checksum), concurrencia con `asyncio.gather` y creación de índices en el arranque. Se saltan automáticamente si Docker no está activo.
- **Tests HTTP:** Validación de contratos, middlewares, códigos de estado y manejo uniforme de errores.

### Comandos de prueba con `uv`

```bash
# 1. Ejecutar toda la suite de tests (65 tests)
uv run pytest -v

# 2. Ejecutar únicamente tests rápidos (sin base de datos real)
uv run pytest -m "not integration"

# 3. Ejecutar tests de integración contra MongoDB real (requiere Docker)
uv run pytest -m "integration"

# 4. Chequeo de calidad y formato con Ruff
uv run ruff check .
```

---

## 6. Contratos de la API HTTP (v1)

### Formato Uniforme de Error
Todas las respuestas de error (`4xx` y `5xx`) responden con la siguiente estructura:
```json
{
  "error": {
    "code": "STRING_IDENTIFIER",
    "message": "Descripción legible del error",
    "details": {},
    "request_id": "f47ac10b-58cc-4372-a567-0e02b2c3d479",
    "timestamp": "2026-10-19T20:00:00Z"
  }
}
```
*(Nota: Los endpoints `/health/live` y `/health/ready` son la única excepción a este formato).*

### Resumen de Endpoints

| Método | Ruta | Código éxito | Descripción |
| :--- | :--- | :---: | :--- |
| `POST` | `/api/v1/documents` | `201 Created` | Persiste un nuevo documento. Normaliza `checksum_sha256` a minúsculas. Devuelve header `Location`. |
| `GET` | `/api/v1/documents/{id}` | `200 OK` | Recupera el documento y texto completo por UUID. |
| `GET` | `/api/v1/documents/by-checksum/{checksum}` | `200 OK` | Recupera el documento por hash SHA-256. |
| `GET` | `/api/v1/documents?skip=0&limit=20` | `200 OK` | Lista paginada determinista (`created_at DESC, id ASC`). **Excluye** `extracted_text`. |
| PATCH | /api/v1/documents/{id} | 200 OK | Actualiza parcialmente ilename o metadata (campos inmutables rechazados con 422). |
| DELETE| /api/v1/documents/{id} | 204 No Content | Elimina el documento por UUID. |
| `GET` | `/health/live` | `200 OK` | Liveness probe: confirma proceso vivo (`{"status": "alive"}`). |
| `GET` | `/health/ready` | `200 OK` / `503` | Readiness probe: verifica conexión activa a MongoDB (`ping`). |

### Códigos de Error Principales
- `404 Not Found` (`DOCUMENT_NOT_FOUND` / `NOT_FOUND`): Recurso o ruta no encontrada.
- `409 Conflict` (`DOCUMENT_ALREADY_EXISTS`): Intento de registrar un checksum duplicado. Devuelve `existing_id`. **Nunca** expone `extracted_text`.
- `413 Payload Too Large` (`PAYLOAD_TOO_LARGE`): Petición rechazada si excede los 14 MB (configurable vía `MAX_PAYLOAD_SIZE_BYTES`), o si el documento BSON superaría el límite de 16 MB de MongoDB. Nunca expone `extracted_text`.
- `422 Unprocessable Entity` (`VALIDATION_ERROR`): Violación de validación (body incompleto, campos desconocidos por `extra="forbid"`, query inválida como `limit=0` o `limit>100`).
- `503 Service Unavailable` (`SERVICE_UNAVAILABLE`): fallo de infraestructura de persistencia (MongoDB caído o una operación de datos superó `MONGODB_OPERATION_TIMEOUT_MS`), capturado sin exponer secretos ni `extracted_text`.
- `500 Internal Server Error` (`INTERNAL_SERVER_ERROR`): excepción inesperada no controlada.

### Endpoint de diagnóstico `GET /trace`

Devuelve la última petición y respuesta capturadas por el middleware de trazado (cuerpo y cabeceras con `extracted_text`, `Authorization`, `Cookie`, `X-API-Key` y claves de secretos redactados).

- Cada réplica del servicio guarda **su propia** última petición en memoria; no hay compartición entre réplicas.
- `/trace` **no tiene autenticación propia**: se asume que solo es accesible desde la red interna.
- Sin petición previa devuelve `404` con formato de error uniforme.

### Endpoint de métricas `GET /metrics`

Expone las métricas del microservicio en formato de texto de Prometheus
(`text/plain; version=0.0.4`), escrito a mano sin `prometheus_client`.

- Cada réplica del servicio mantiene **sus propios contadores en memoria**; no hay compartición entre réplicas.
- `/metrics` **no tiene autenticación propia**: se asume que solo es accesible desde la red interna. Traefik no debe enrutar `/metrics` al exterior.
- Siempre devuelve `200`, incluso si MongoDB no responde (`mongodb_up 0`).
- El ping a MongoDB usa un timeout corto configurable (`MONGODB_PING_TIMEOUT_MS`, default 2000 ms).

---

## 7. Decisiones Técnicas y Pendientes con el Equipo

1. **Invocador de `persistence`:** Se asume que el **orquestador** es quien invoca a este microservicio tras recibir los datos extraídos del servicio `extractor`.
2. **Checksum SHA-256:** Calculado por el extractor a partir del stream binario del PDF. `persistence` confía en el valor recibido, lo normaliza a minúsculas y garantiza unicidad estricta atómica en base de datos.
3. **Identificador del Documento:** Generado como UUID v4 por `persistence` en el momento de la inserción.
4. **Política ante Duplicados:** `persistence` responde `409 Conflict` con el ID existente. El orquestador decide si devuelve el documento al usuario o informa la colisión.
5. **Inmutabilidad del Texto:** El texto extraído es estrictamente de solo lectura una vez guardado (WORM: *write-once, read-many*).
6. **Operación `PATCH`:** Se acordó diferir la actualización parcial de metadatos a la versión **v1.1**, manteniendo el MVP limpio e inmutable.
7. **Política de Borrado:** Implementado borrado físico (hard delete) en v1. Si el equipo requiere auditoría o GDPR detallado, se evaluará soft-delete (`deleted_at`) en v1.1.

---

## 8. Acceso desde otros servicios

Desde otros servicios de la red `pdf-extractortext_pdf-network`, el microservicio `persistence` se alcanza por su alias DNS (el nombre del servicio en Compose):

- **URL interna:** `http://persistence:8000`
- **Red:** `pdf-extractortext_pdf-network` (externa; debe existir antes de ejecutar `docker compose up`).
- **Publicación de puertos:** el servicio solo declara `expose: ["8000"]`; **no se publica en el host** salvo que se agregue `ports` al servicio `persistence` en `docker-compose.yml`.

### Verificación de conectividad

Desde cualquier contenedor de la misma red, por ejemplo con `curlimages/curl`:

```bash
docker run --rm --network pdf-extractortext_pdf-network curlimages/curl -s -o /dev/null -w "%{http_code}" http://persistence:8000/health/ready
```

Respuesta esperada: `200` si MongoDB responde; `503` si MongoDB no responde o no está listo.

### Advertencia

El puerto `8000` está fijo tanto en `docker-compose.yml` (`expose`) como en el healthcheck del servicio (`http://127.0.0.1:8000/health/ready`). Si se cambia `APP_PORT`, hay que actualizar ambos lugares **y** la URL interna (`http://persistence:<nuevo-puerto>`).


### Lifecycle seguro y apagado ordenado (SIGTERM)

- **Pre-check de salud en operaciones:** Antes de aceptar operaciones sobre /api/v1/documents contra MongoDB, el servicio valida conectividad activa con timeout (MONGODB_PING_TIMEOUT_MS); si MongoDB no responde, responde 503 Service Unavailable (SERVICE_UNAVAILABLE) con el formato uniforme de error.
- **Apagado ordenado (SIGTERM):** El contenedor configura STOPSIGNAL SIGTERM (stop_signal: SIGTERM, stop_grace_period: 10s en Compose) y el lifespan de FastAPI ejecuta wait close_client() al detenerse, emitiendo el evento estructurado mongodb_client_closed.
- **Endpoints administrativos:** No se exponen endpoints públicos de control (pause, 
esume, shutdown), priorizando el apagado ordenado mediante SIGTERM gestionado por el orquestador.
