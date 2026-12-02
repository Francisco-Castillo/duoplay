# Arquitectura (estado: etapa 0)

SPA sin build: HTML, CSS y JavaScript vanilla con ES modules, servida tal cual por GitHub Pages. Sin dependencias de runtime salvo supabase-js por CDN. `package.json` no tiene dependencias: solo habilita ES modules y `npm test` (runner nativo de Node).

## Módulos

| Módulo | Responsabilidad |
|---|---|
| `index.html` | Shell: CSP, carga de supabase-js con SRI, cabecera, selector de idioma, aviso del sistema, contenedor `#app` y navegación inferior |
| `404.html` | Redirige a la raíz de la app ante rutas inexistentes de GitHub Pages |
| `config/environments.js` | URL y clave anon (públicas) por entorno. `localhost` → `dev`; cualquier otro host → `prod`. Sin valores todavía |
| `src/main.js` | Arranque: i18n, store, shell y router. Renderiza la vista actual y gestiona el foco |
| `src/core/router.js` | Router por hash. `parseHash` y `matchRoute` son puras; `createRouter` escucha `hashchange` |
| `src/core/store.js` | Estado plano con `get`, `set` parcial y `subscribe` (solo notifica si hubo cambios) |
| `src/core/supabase-client.js` | Informa si supabase-js cargó y si el entorno está configurado. No crea cliente (etapa 1) |
| `src/i18n/i18n.js` | `translate` y `resolveInitialLocale` puras; `createI18n` añade carga por `fetch`, persistencia y `applyTranslations` |
| `src/i18n/format.js` | Números, fechas, horas y plurales con `Intl`, por locale y zona horaria |
| `src/i18n/locales/*.json` | Textos es y pl. `_meta.review_status` indica el estado de revisión |
| `src/ui/*` | Componentes sin estado: iconos, marca, tarjeta, selector de idioma |
| `src/views/*` | Una pantalla por ruta. Contrato: `render({ t })` devuelve un nodo DOM |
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
| `connect-src` | `'self'` + `https://*.supabase.co` + `wss://*.supabase.co` | `fetch` de traducciones, y API y Realtime de Supabase (preautorizado para la etapa 1) |
| `base-uri` | `'none'` | Impide inyectar `<base>` |
| `form-action` | `'none'` | La app no envía formularios nativos |

Limitaciones: `frame-ancestors` y `report-uri` no funcionan en un `<meta>`, así que no hay protección contra clickjacking mediante CSP. Si se cambia de hosting a uno con cabeceras, conviene moverla allí. `*.supabase.co` admite cualquier proyecto de Supabase; se puede acotar al subdominio exacto cuando exista el proyecto.

`404.html` tiene su propia CSP: solo permite su único script, identificado por hash `sha256`. Si se edita ese script, hay que recalcular el hash.

**Al actualizar supabase-js:** cambiar versión en la URL del `<script>`, el `integrity` y la CSP de `index.html`. El hash se calcula sobre el archivo exacto y se contrasta con el del paquete npm.

## Despliegue y entornos

- GitHub Pages, rama `main`, raíz. URL: `https://francisco-castillo.github.io/duoplay/`.
- Con `config/environments.js`, el sitio publicado usa `prod`. Cuando exista solo el proyecto de desarrollo de Supabase (etapa 1) habrá que decidir cómo apuntarlo (por ejemplo, `prod` temporalmente igual a `dev`).
- Servidor local: `python3 -m http.server 8000` (los ES modules no funcionan desde `file://`).

## Pruebas

`npm test` ejecuta `node --test` sobre `tests/`: i18n (interpolación, fallback, plurales en polaco, persistencia), paridad de claves es/pl, router, store, entornos y detección de supabase-js. Las pruebas visuales y de integración en navegador son manuales.
