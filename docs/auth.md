# Autenticación y perfil (estado: etapa 2 completa)

Supabase Auth con email y contraseña, confirmación de email obligatoria y flujo PKCE.

## Flujos

| Flujo | Cómo funciona |
|---|---|
| Registro | `signUp` con `display_name` e `ui_language` como metadatos; el trigger de la base crea el perfil y sanea los metadatos. La respuesta es idéntica exista o no la cuenta (no se revelan correos registrados) |
| Confirmación | El enlace vuelve a la app con `?code=`; supabase-js lo canjea (PKCE), `main.js` limpia la URL y la sesión nueva redirige al perfil. Si el código no se puede canjear (p. ej. otro navegador), se avisa y se lleva al login |
| Login / logout | `signInWithPassword` / `signOut`. La sesión se persiste en `localStorage` (gestión de supabase-js) |
| Recuperación | `resetPasswordForEmail`; el enlace dispara `PASSWORD_RECOVERY` y lleva a `#/reset-password`, donde se fija la contraseña nueva |
| Enlace vencido o usado | Supabase devuelve `error_code` (en la query o en `#error=…`); se interpreta antes de iniciar el router y se muestra en el login |

## Acceso por rutas

`public`: inicio, acerca de, restablecer contraseña. `guest` (solo sin sesión): login, registro, recuperar. `private`: perfil. Es solo orden de navegación: la autorización real de los datos la dan las políticas RLS.

## Configuración del panel (proyecto `duoplay-dev`)

1. **Authentication → URL Configuration**
   - Site URL: `https://francisco-castillo.github.io/duoplay/`
   - Redirect URLs: `https://francisco-castillo.github.io/duoplay/**`, `http://localhost:8000/**`, `http://127.0.0.1:8000/**`
2. **Authentication → Sign In / Providers → Email:** confirmación de email activada (verificado) y largo mínimo de contraseña 8.
3. **Plantillas de correo:** por defecto (en inglés). Editarlas exige SMTP propio; se resolverá antes del lanzamiento.

El correo integrado permite pocos envíos por hora (2 según la documentación de Supabase). La interfaz muestra un aviso claro al alcanzarlo.

## Usuarios de prueba sin gastar correos

Authentication → Users → **Add user → Create new user**, con **Auto Confirm User** marcado. El trigger crea el perfil igual (con nombre `user-xxxxxxxx`).

## Pruebas manuales recomendadas

1. `python3 -m http.server 8000` y abrir `http://localhost:8000`.
2. Login con un usuario de prueba: lleva a "Perfil"; recargar conserva la sesión; "Cerrar sesión" vuelve al inicio.
3. Abrir `#/profile` sin sesión: redirige al login.
4. Login con contraseña incorrecta: mensaje traducido, sin detalles del servidor.
5. Registro real (consume 1 correo): llega el correo, el enlace confirma y entra al perfil.
6. Recuperación (consume 1 correo): el enlace lleva a "Nueva contraseña" y permite entrar con la nueva.

## Perfil

La pantalla `#/profile` permite elegir avatar (8 SVG de `assets/avatars/`), nombre, país, idioma nativo, idioma de aprendizaje (opcional) y zona horaria. Solo se envían a la base las columnas que cambiaron y que están permitidas por el `GRANT UPDATE` de la migración 0002.

- **Perfil completo** = nombre, país e idioma nativo. Si falta algo, se muestra un aviso (no se bloquea la navegación; las funciones que lo necesiten lo exigirán cuando existan).
- **Zona horaria:** la base crea los perfiles con `UTC`; mientras siga así se sugiere la del dispositivo. La lista sale de `Intl.supportedValuesOf('timeZone')`; si Postgres rechaza un nombre, se informa el error.
- **Nombres de países e idiomas:** vienen de los catálogos (códigos) y se muestran con `Intl.DisplayNames` en el idioma de interfaz.
- **Idioma de interfaz:** con sesión, el idioma del perfil manda sobre el guardado en el dispositivo (una vez por sesión, salvo que la persona ya haya elegido otro en esa visita). Cambiar de idioma con sesión iniciada lo guarda en el perfil (`ui_language`).
- **Pendiente:** cambiar contraseña o correo estando logueado y eliminar la cuenta.
