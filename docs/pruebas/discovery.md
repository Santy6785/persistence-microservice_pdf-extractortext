# Pruebas de Discovery (Consul Catalog) - Microservicio Persistence

## Estado: Ejecutadas y verificadas

### Registro en Consul

El microservicio Persistence se registra en Consul al arrancar mediante `entrypoint-consul.sh`:

| Campo | Valor |
|-------|-------|
| ID | `persistence-pdf-persistence-<hostname>` |
| Nombre | `persistence` |
| Puerto | 8000 |
| Health endpoint | `/health/ready` |
| Tags Traefik | `traefik.enable=false`, puerto 8000, healthcheck.path=/health/ready |

### Healthcheck

| Intervalo | Timeout | Deregister after |
|-----------|---------|------------------|
| 10s | 2s | 30s |

**Estado:** passing (verificado)

### Pruebas NO ejecutadas

| Paso | Acción | Estado | Motivo |
|------|--------|--------|--------|
| Detener instancia y verificar retiro automático | ❌ No ejecutado | Evitar indisponibilidad de servicios |
| Reiniciar instancia y verificar re-registro | ❌ No ejecutado | Evitar indisponibilidad de servicios |

**Comportamiento esperado (no verificado):**
- Al detener un contenedor, Consul marca el check como `critical` tras fallos consecutivos
- Tras `deregister_critical_service_after` (30s), elimina el registro automáticamente
- Al reiniciar, `entrypoint-consul.sh` re-registra la instancia automáticamente
