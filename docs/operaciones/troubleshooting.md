# Solución de Problemas - Microservicio Persistence

## Persistence no se registra en Consul

**Síntoma:** El contenedor del persistence arranca pero no aparece en Consul Catalog.

**Verificar:**
1. Que el archivo `entrypoint-consul.sh` esté montado en el contenedor
2. Que las variables de entorno `CONSUL_HTTP_ADDR`, `SERVICE_NAME`, `SERVICE_PORT`, `SERVICE_HEALTH_PATH` estén definidas
3. Los logs del contenedor:
   ```bash
   docker logs pdf-persistence
   ```

## Persistence no puede conectar a MongoDB

**Síntoma:** El servicio de persistencia no puede conectar a MongoDB.

**Verificar:**
1. Que MongoDB esté ejecutándose: `docker ps --filter "name=mongodb"`
2. Que el healthcheck de MongoDB pase: `docker inspect --format='{{.State.Health.Status}}' mongodb`
3. Que la URI de conexión sea correcta: `mongodb://<user>:<pass>@mongodb:27017/?authSource=admin`
4. Que las credenciales coincidan con las definidas en `MONGO_INITDB_ROOT_USERNAME/PASSWORD`

## Orquestador no puede conectar a Persistence

**Síntoma:** El orquestador no puede comunicarse con Persistence.

**Verificar:**
1. Que Persistence esté registrado en Consul
2. Que la URL `PERSISTENCE_SERVICE_URL` sea correcta (`http://persistence:8000`)
3. Los logs del contenedor del orquestador:
   ```bash
   docker logs pdf-orchestrator
   ```
