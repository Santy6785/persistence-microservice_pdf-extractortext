# Mantenimiento - Microservicio Persistence

## Tareas periódicas

| Tarea | Frecuencia | Comando |
|-------|------------|---------|
| Verificar salud del servicio | Semanal | `curl http://persistence:8000/health/ready` |
| Verificar registro en Consul | Semanal | `docker exec consul curl -s http://127.0.0.1:8500/v1/catalog/service/persistence` |
| Verificar logs | Semanal | `docker logs pdf-persistence --tail 50` |
| Ejecutar tests | Cada cambio | `uv run pytest -v` |
| Ejecutar lint | Cada cambio | `uv run ruff check .` |

## Verificar salud del Persistence

```bash
# Health check
curl -s http://persistence:8000/health/ready

# Respuesta esperada (200):
# {"status": "ready", "database": "connected"}
```

## Verificar registro en Consul

```bash
docker exec consul curl -s http://127.0.0.1:8500/v1/catalog/service/persistence
```

## Verificar logs

```bash
docker logs pdf-persistence --tail 50