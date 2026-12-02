# DuoPlay

Plataforma privada de juegos para dos personas en pareja: retos diarios, minijuegos y progreso compartido, en español y polaco. Diseñada para parejas de cualquier país.

**Estado:** etapa 0a (preparación del repositorio). Todavía no hay código de aplicación.

## Stack

HTML, CSS y JavaScript vanilla (ES modules), Supabase (PostgreSQL, Auth, Realtime, RLS) y GitHub Pages. Sin framework ni build step.

## Documentación

- [CLAUDE.md](CLAUDE.md): reglas y alcance del proyecto.
- [docs/setup.md](docs/setup.md): entorno local, verificación de herramientas y conexión con GitHub.

## Seguridad

Este repositorio es **público**. No se versionan credenciales privadas: nunca `service_role`, contraseñas de base de datos ni tokens. La clave `anon` de Supabase es pública por diseño; la protección de los datos la dan Supabase Auth y las políticas RLS.
