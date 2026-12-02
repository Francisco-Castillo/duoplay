# DuoPlay

Plataforma privada de juegos para dos personas en pareja: retos diarios, minijuegos y progreso compartido, en español y polaco. Diseñada para parejas de cualquier país.

**Estado:** etapa 0 (fundación). Hay shell, router, i18n es/pl y pantalla de bienvenida; todavía sin Supabase, autenticación ni funcionalidades de negocio.

## Ejecutar y probar

```bash
python3 -m http.server 8000   # abrir http://localhost:8000
npm test                      # pruebas unitarias (Node ≥ 20, sin dependencias)
```

## Stack

HTML, CSS y JavaScript vanilla (ES modules), Supabase (PostgreSQL, Auth, Realtime, RLS) y GitHub Pages. Sin framework ni build local (el despliegue solo añade una versión a las URLs para invalidar la caché).

## Documentación

- [CLAUDE.md](CLAUDE.md): reglas y alcance del proyecto.
- [docs/architecture.md](docs/architecture.md): módulos, decisiones, CSP y despliegue.
- [docs/setup.md](docs/setup.md): entorno local, verificación de herramientas y conexión con GitHub.

## Seguridad

Este repositorio es **público**. No se versionan credenciales privadas: nunca `service_role`, contraseñas de base de datos ni tokens. La clave `anon` de Supabase es pública por diseño; la protección de los datos la dan Supabase Auth y las políticas RLS.
