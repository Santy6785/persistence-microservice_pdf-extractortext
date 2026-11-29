# Pruebas de Resiliencia - Microservicio Persistence

## Estado: No ejecutadas (requieren contenedores en ejecución)

Las pruebas de resiliencia NO se ejecutaron para evitar causar indisponibilidad de servicios utilizados por otros desarrolladores.

## Resiliencia implementada

El microservicio Persistence tiene:

- **Healthcheck:** `mongosh --eval 'db.runCommand({ ping: 1 }).ok'` cada 5s, timeout 5s, 10 retries, start_period 5s
- **Índices MongoDB:** `checksum_sha256` único, `created_at` compuesto con `_id`
- **Apagado ordenado:** `STOPSIGNAL SIGTERM`, `stop_grace_period: 10s`

## Pruebas no ejecutadas

| Prueba | Estado | Motivo |
|--------|--------|--------|
| Healthcheck de MongoDB | ❌ No ejecutado | Requiere contenedor en ejecución |
| Conexión de Persistence a MongoDB | ❌ No ejecutado | Requiere contenedores en ejecución |
| Retiro de instancias unhealthy | ❌ No ejecutado | Requiere detener instancia |
| Recuperación de instancias | ❌ No ejecutado | Requiere reiniciar instancia |
