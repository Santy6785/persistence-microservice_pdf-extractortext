# Inicio y Apagado - Microservicio Persistence

## Inicio

```bash
# Desde el directorio del microservicio
docker compose up -d --build
```

## Apagado

```bash
# Desde el directorio del microservicio
docker compose down
```

## Reinicio de un servicio individual

```bash
docker compose restart
```

## Verificación de estado

```bash
# Ver estado del contenedor
docker ps --filter "name=persistence"

# Ver logs
docker logs pdf-persistence --tail 50

# Verificar registro en Consul
docker exec consul curl -s http://127.0.0.1:8500/v1/catalog/service/persistence

# Verificar health check
curl http://persistence:8000/health/ready
```
