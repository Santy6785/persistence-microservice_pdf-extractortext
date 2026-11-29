# Instalación desde Cero - Microservicio Persistence

## Requisitos previos

- Docker Desktop instalado y en ejecución
- [`uv`](https://docs.astral.sh/uv/) instalado (para ejecutar pruebas en el host)
- La red `pdf-extractortext_pdf-network` debe existir (creada por la infraestructura externa en `Dockers/`)
- Consul, Traefik y MongoDB deben estar levantados (infraestructura externa en `Dockers/`)

## Paso 1: Configurar variables de entorno

Copiar `.env.example` a `.env` y completar los valores:

```bash
cp .env.example .env
```

Editar `.env` con los valores reales (no commitear este archivo):

```env
MONGODB_URI=mongodb://user:pass@mongodb:27017/?authSource=admin
CONSUL_HTTP_ADDR=consul:8500
CONSUL_HTTP_TOKEN=
```

## Paso 2: Levantar el servicio

Desde el directorio `persistence-microservice_pdf-extractortext/`:

```bash
docker compose up -d --build
```

## Paso 3: Verificar el despliegue

```bash
# Verificar que el contenedor esté arriba
docker ps --filter "name=persistence"

# Verificar registro en Consul
docker exec consul curl -s http://127.0.0.1:8500/v1/catalog/service/persistence

# Verificar health check
curl http://persistence:8000/health/ready
```

## Orden de arranque del sistema completo

1. Consul
2. Traefik
3. MongoDB
4. **Persistence** (depende de MongoDB)
5. Extractor
6. Orquestador
7. Frontend

## Comandos de parada

```bash
docker compose down
```
