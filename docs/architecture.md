# Arquitectura (estado: etapa 5)

SPA sin build: HTML, CSS y JavaScript vanilla con ES modules, servida tal cual por GitHub Pages. Sin dependencias de runtime salvo supabase-js por CDN. `package.json` no tiene dependencias: solo habilita ES modules y `npm test` (runner nativo de Node).

## Módulos

| Módulo | Responsabilidad |
|---|---|
| `index.html` | Shell: CSP, carga de supabase-js con SRI, cabecera, selector de idioma, aviso del sistema, contenedor `#app` y navegación inferior |
| `404.html` | Redirige a la raíz de la app ante rutas inexistentes de GitHub Pages |
| `config/environments.js` | URL y clave publishable (públicas) por entorno. `localhost` → `dev` (proyecto `duoplay-dev`); cualquier otro host → `prod`, todavía sin configurar |
| `src/main.js` | Arranque: i18n, store, shell y router. Renderiza la vista actual y gestiona el foco |
| `src/core/router.js` | Router por hash. `parseHash` y `matchRoute` son puras; `createRouter` escucha `hashchange` |
| `src/core/access.js` | Reglas de acceso por ruta (`public`, `guest`, `private`), función pura |
| `src/core/session.js` | Estado de sesión (`status`, `userId`, `email`, `recovery`, `available`); sin tokens. Se suscribe antes de pedir la sesión |
| `src/core/auth-redirect.js` | Interpreta y limpia la URL de retorno de los correos (`?code`, `error_code`) |
| `src/core/store.js` | Estado plano con `get`, `set` parcial y `subscribe` (solo notifica si hubo cambios) |
| `src/core/supabase-client.js` | Único lugar que crea el cliente de Supabase (PKCE, sesión persistente). `getSupabaseStatus` informa librería y entorno. Si falta alguno, `getClient` lanza `SupabaseUnavailableError` |
| `src/data/auth.repo.js` | Único uso de `client.auth`: registro, login, logout, reenvío, recuperación; lanza `AuthError` con el código de Supabase |
| `src/data/profiles.repo.js` | Lee y actualiza solo el propio perfil, enviando únicamente las 7 columnas editables (una prueba las compara con la migración) |
| `src/services/` | Lógica de cliente pura: `validation.js` (reglas de formulario, reflejo del servidor), `auth-errors.js` y `profile-errors.js` (errores a claves i18n), `profile-form.js` (completitud, cambios, zona horaria) y `avatars.js` (colección) |
| `src/i18n/names.js` | Nombres de países e idiomas con `Intl.DisplayNames` |
| `src/data/catalogs.repo.js` | Primer repositorio: lee `languages` y `countries` (lectura pública por RLS) y `verifyConnection` |
| `src/i18n/i18n.js` | `translate` y `resolveInitialLocale` puras; `createI18n` añade carga por `fetch`, persistencia y `applyTranslations` |
| `src/i18n/format.js` | Números, fechas, horas y plurales con `Intl`, por locale y zona horaria |
| `src/i18n/locales/*.json` | Textos es y pl. `_meta.review_status` indica el estado de revisión |
| `src/ui/*` | Componentes sin estado: iconos, marca, tarjeta, selector de idioma, campos de formulario, avisos, avatar y selector de avatares |
| `src/views/*` | Una pantalla por ruta. Contrato: `render({ t })` devuelve un nodo DOM |
| `src/views/home/` | `/`: bienvenida pública sin sesión; con sesión, `dashboard.js` (pareja, reto del día, progreso individual y compartido, y resumen del juego). Muestra el reto del día y el XP real (individual y de la pareja) que calcula el servidor |
| `src/views/challenges/` | `/challenges`: reto del día, completarlo y ver el estado de ambos. La tarjeta del reto vive en `src/ui/challenge-card.js` |
| `src/views/games/` | `/games`: menú de juegos (`hub.js`, una tarjeta por juego del catálogo). `/games/questions` y `/games/culture` usan el mismo motor de partidas (`games.js`, parametrizado por la definición del juego); partes en `actions.js`, `question-cards.js` (texto libre y tarjeta con respuestas y veredicto), `choice-cards.js` (opción múltiple), `live-view.js` (modo simultáneo) y `dom.js` |
| `src/data/games.realtime.js`, `src/services/live-state.js` | Modo simultáneo: suscripción Realtime (aviso → releer, con respaldo periódico) y estado de la ronda en vivo (fase, cuenta regresiva, desfase con el reloj del servidor; puro, el reloj entra como parámetro) |
| `src/data/games.repo.js`, `src/services/game-state.js`, `src/services/game-catalog.js`, `src/services/culture-state.js` | Lectura de la partida más reciente por juego y RPC (incluida `get_culture_results`); fase de la partida, preguntas abiertas y de opción múltiple, validación y errores a claves i18n; catálogo de juegos (tipo, ruta, formato, textos); resultados de Cultura (puro). Agregar un juego = una entrada en el catálogo + sus claves i18n + su contenido en el servidor |
| `src/views/games/escape.js`, `escape-room.js`, `escape-cards.js`, `src/services/escape-state.js` | `/games/escape`: Escape room cooperativo, asíncrono o simultáneo (invitación, sala de espera, "unirme" y tiempo objetivo suave con cuenta regresiva que no cierra nada). Vista propia porque no usa preguntas: todo su estado sale de `get_escape_state` (mi pista, ayuda, intentos, notas y acertijos terminados). Mismo esquema de refresco que el motor de partidas (Realtime → releer, con sondeo de respaldo y `flash` para avisos de un solo uso). Reutiliza abandono, avisos y catálogo. `escape-state.js` es puro: fases (incluida la sala de espera), acertijo vigente, meta de tiempo, validación y errores a claves i18n |
| `src/views/profile/delete-account.js`, `src/data/account.repo.js`, `src/services/account-deletion.js` | Zona de riesgo del perfil: eliminar la cuenta en dos pasos (abrir y escribir el propio correo). Llama a la RPC `delete_my_account` (sin parámetros), limpia la sesión local con `signOutLocal` (sin llamar al servidor, la cuenta ya no existe) y lleva a `/login` con un aviso. `account-deletion.js` es puro: confirmación y errores a claves i18n |
| `src/views/progress/` | `/progress`: logros individuales (violeta) y de pareja (coral) con su progreso, logros de la otra persona y estadísticas personales y compartidas. Se enlaza desde el dashboard (sin ítem propio en el menú) |
| `src/data/progress.repo.js`, `src/services/progress-state.js` | RPC `get_achievements` / `get_stats` y lectura de los logros de la pareja (RLS); agrupación, progreso, precisión y filas de estadísticas (puro). Pedir los logros los evalúa y desbloquea en el servidor |
| `src/data/challenges.repo.js`, `src/services/challenge-state.js` | RPC de retos y progreso; estado, idioma del contenido y errores a claves i18n (puro) |
| `src/services/couple-state-loader.js`, `dashboard-state.js`, `level-progress.js` | Lectura compartida de perfil + pareja vigente; qué mostrar en el dashboard; nivel a partir del XP (100 XP por nivel, regla provisoria) |
| `assets/css/*` | `tokens.css` (variables), `base.css`, `components.css`, `views/home.css` |

Dependencia: vistas → ui/core/i18n. Ningún módulo de `core` ni `i18n` conoce las vistas.

## Decisiones

- **Rutas por hash.** GitHub Pages no reescribe rutas profundas. Con `#/about` el servidor solo ve `/duoplay/`, así que recargar nunca da 404, y todos los recursos usan rutas **relativas** para funcionar bajo `/duoplay/`.
- **Carga diferida por ruta** con `import()`.
- **i18n propia (~100 líneas).** Claves jerárquicas, fallback a `es` con aviso por consola, plurales con `Intl.PluralRules` (claves `_one`, `_few`, `_many`, `_other`; el polaco usa tres formas). Cambiar de idioma re-renderiza el shell y la vista sin recargar. Idioma inicial: guardado en `localStorage` → `navigator.languages` → `es`. Persistirlo en el perfil llega en la etapa 2.
- **Textos fijos fuera de los JSON:** los nombres de idioma (autónimos «Español», «Polski»), el nombre propio «DuoPlay» y los mensajes bilingües de `<noscript>` y de fallo de carga de traducciones, que no pueden depender de los JSON.
- **supabase-js 2.120.0 (UMD) con SRI.** El hash `sha384-52qrr4g2…` coincide con el de `dist/umd/supabase.js` del paquete publicado en npm. Si el script no carga (red, CDN o SRI), `main.js` muestra un aviso y el resto funciona. Un `import` ESM no admite SRI, por eso se usa el script clásico.
- **Registro español neutro:** textos impersonales o dirigidos a la pareja, sin voseo ni tuteo, para servir a cualquier país hispanohablante.

## Política de seguridad de contenido (CSP)

Se define con `<meta http-equiv>` en `index.html`, porque GitHub Pages no permite configurar cabeceras HTTP.

| Directiva | Valor | Motivo |
|---|---|---|
| `default-src` | `'none'` | Todo lo no listado queda bloqueado |
| `script-src` | `'self'` + URL exacta de supabase-js | Módulos propios y solo ese archivo del CDN. Sin `unsafe-inline` ni `unsafe-eval` |
| `style-src` | `'self'` | Solo hojas propias; sin estilos en línea |
| `img-src` | `'self'` | Favicon e imágenes propias (los SVG son en línea) |
| `connect-src` | `'self'` + `https://kpxvpibcukaktezieufk.supabase.co` + su `wss://` | `fetch` de traducciones y API y Realtime del proyecto `duoplay-dev`, sin comodines. Una prueba exige que cada proyecto configurado figure aquí |
| `base-uri` | `'none'` | Impide inyectar `<base>` |
| `form-action` | `'none'` | La app no envía formularios nativos |

Limitaciones: `frame-ancestors` y `report-uri` no funcionan en un `<meta>`, así que no hay protección contra clickjacking mediante CSP. Si se cambia de hosting a uno con cabeceras, conviene moverla allí.

`404.html` tiene su propia CSP: solo permite su único script, identificado por hash `sha256`. Si se edita ese script, hay que recalcular el hash.

**Al actualizar supabase-js:** cambiar versión en la URL del `<script>`, el `integrity` y la CSP de `index.html`. El hash se calcula sobre el archivo exacto y se contrasta con el del paquete npm.

## Despliegue y entornos

- GitHub Pages, desplegado por GitHub Actions en cada push a `main` (con tests previos y versionado `?v=<commit>` de los recursos; ver `docs/setup.md`). El código fuente se sirve tal cual en local.
- (Antes: rama `main`, raíz.) URL: `https://francisco-castillo.github.io/duoplay/`.
- El sitio publicado usa `prod`, que **temporalmente apunta al proyecto de desarrollo** (sin datos reales aún; ver comentario en `config/environments.js`). Al crear el proyecto de producción hay que completar `prod` y agregar su dominio a `connect-src`.
- Servidor local: `python3 -m http.server 8000` (los ES modules no funcionan desde `file://`).

## Pruebas

`npm test` ejecuta `node --test` sobre `tests/`: i18n (interpolación, fallback, plurales en polaco, persistencia), paridad de claves es/pl, router, store, entornos, cliente de Supabase (con doble de prueba), repositorio de catálogos, sesión, acceso, repositorios de auth y perfiles, validaciones, mapeo de errores, guardia de claves i18n y dos pruebas de seguridad: la configuración solo contiene claves públicas y la CSP solo permite los proyectos configurados. La seguridad de la base de datos se prueba con `supabase/tests/` (ver `supabase/README.md`). Las pruebas visuales y de integración en navegador son manuales.
