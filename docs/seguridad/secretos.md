# Gestión de Secretos - Microservicio Persistence

## Reglas generales

1. **No commitear archivos `.env`** con valores reales de credenciales.
2. Usar `.env.example` como plantilla con valores vacíos o placeholders.
3. Los valores reales se inyectan mediante variables de entorno del host o archivos `.env` locales.
4. Nunca incluir tokens, contraseñas o claves en el código fuente.

## Variables sensibles

| Variable | Descripción | Secreto? |
|----------|-------------|----------|
| `MONGODB_URI` | Cadena de conexión a MongoDB | Sí |
| `CONSUL_HTTP_TOKEN` | Token para operaciones de registro/desregistro | Sí |

## Cómo configurar los secretos

1. Copiar `.env.example` a `.env` en el directorio del microservicio:
   ```bash
   cp .env.example .env
   ```

2. Editar `.env` con los valores reales (nunca commitear este archivo):
   ```env
   MONGODB_URI=mongodb://user:pass@mongodb:27017/?authSource=admin
   CONSUL_HTTP_TOKEN=
   ```

3. Verificar que `.env` esté en `.gitignore` o no esté versionado.

## Recomendaciones de producción

1. Usar Docker Secrets o HashiCorp Vault para gestión de secretos
2. Rotar tokens periódicamente
3. No usar el usuario root para operaciones de aplicación
