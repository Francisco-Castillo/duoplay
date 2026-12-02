# Entorno local y conexión con GitHub

## 1. Verificación del entorno (2026-12-01)

| Herramienta | Resultado | Uso en DuoPlay |
|---|---|---|
| git | 2.43.0 | Control de versiones |
| Node.js | v22.23.2 (npm 10.9.8) | Solo tests unitarios del cliente con `node --test` (disponible). No se instalan dependencias npm. |
| Python 3 | 3.12.3 | Servidor estático local: `python3 -m http.server` |
| GitHub CLI (`gh`) | No instalado | No necesario; se conecta con `git remote` |

## 2. Identidad de commits (repo público)

En un repositorio público el correo de cada commit queda visible. Se usa el correo `noreply` de GitHub y se configura **solo en este repositorio** (sin tocar la configuración global):

```bash
git config user.name  "TU NOMBRE"
git config user.email "ID+USUARIO@users.noreply.github.com"
```

El correo `noreply` figura en GitHub → Settings → Emails (con la opción "Keep my email addresses private" activada). Opcionalmente, activar también "Block command line pushes that expose my email".

## 3. Crear y conectar el repositorio remoto

Pasos que realiza la persona propietaria con sus credenciales:

1. En GitHub: **New repository** → nombre `duoplay` → visibilidad **Public** → sin README, sin `.gitignore`, sin licencia (el repo debe quedar vacío).
2. Conectar y publicar desde este directorio:

```bash
git remote add origin https://github.com/USUARIO/duoplay.git
git push -u origin main
```

Si Git pide autenticación por HTTPS, usar un Personal Access Token, o bien SSH:

```bash
git remote add origin git@github.com:USUARIO/duoplay.git
```

## 4. Publicación con GitHub Pages (se hará en la etapa 0)

Settings → Pages → Source: **GitHub Actions**. Cada push a `main` ejecuta `.github/workflows/deploy.yml`: corre `npm test`, genera el sitio con `scripts/stamp-version.mjs` y lo despliega. La URL será `https://USUARIO.github.io/duoplay/`.

El paso de versionado añade `?v=<commit>` a los módulos, hojas de estilo y textos JSON, para que cada despliegue invalide la caché del navegador (GitHub Pages no permite configurar cabeceras). El código fuente no cambia: en local se sigue usando tal cual, sin build. Para probar el resultado: `node scripts/stamp-version.mjs _site local1` y servir `_site/`.

## 5. Servidor local (a partir de la etapa 0)

```bash
python3 -m http.server 8000
```

Abrir `http://localhost:8000`. Los ES modules no funcionan desde `file://`.
