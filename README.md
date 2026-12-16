# QDD

PWA para compartir disponibilidad con amigos sin compartir el calendario.

La idea: de los demás solo ves **bloques ocupados opacos** (inicio y fin, nada
más: ni título, ni sitio, ni motivo). Lo que la app enseña es el **tiempo libre
en común** de las personas que selecciones. El calendario es **continuo**: no
hay fecha límite, se van añadiendo días conforme avanzas, y los eventos pasados
se borran solos.

## Estado: v0.6 temporal (interfaz pendiente de resolver de otra forma)

Con cuentas y sincronización vía Supabase; sin sesión sigue habiendo modo demo.

- Cuenta con correo y contraseña (Auth de Supabase, sin librerías: fetch a
  pelo). Tus bloques se sincronizan; el título de cada bloque se guarda solo
  en tu dispositivo y nunca sube al servidor.
- Amistades por código de invitación de 8 caracteres, con solicitudes que se
  aceptan o rechazan. Solo los amigos aceptados ven tus bloques opacos.
- Modo demo sin sesión (Lucía, Marco y Sara, inventados) para probar la idea.
- Filtro de personas: el hueco común se recalcula con quien selecciones.
- Hueco mínimo (1/2/3 h) y franja del día (todo el día / 9–23 / tardes), para
  que "libre a las 4 de la mañana" no cuente como plan.
- Bloques propios con título privado, guardados en `localStorage`; los que ya
  pasaron se purgan al abrir la app.
- Visualización en cuadrícula semanal (matriz días × horas, como la vista de
  semana de Google Calendar): columnas de lunes a domingo, filas de horas,
  bloques opacos rayados, huecos comunes en verde con su horario, y tus
  bloques con borde amarillo y título solo para ti. Tocar un hueco verde
  rellena el formulario; tocar tu bloque lo borra.
- Navegación lateral entre semanas (deslizar, flechas, teclado) sin fecha
  límite, botón Hoy, y vista mensual con mapa de calor de horas libres en
  común por día; tocar un día salta a su semana.
- Herramientas de turnos: plantillas M/T/N editables, patrón repetible
  (p. ej. `M M T T N D D` × 4) para registrar tiempo ocupado a gran escala y
  copiar/pegar los bloques propios de una semana en las siguientes, saltando
  duplicados exactos.
- PWA instalable con shell offline (manifest + service worker). Sin
  dependencias, sin build: HTML/CSS/JS en `index.html`.

Para probarlo: abre `index.html` en el navegador, o sirve la carpeta
(`python3 -m http.server`) para que el service worker funcione. La instalación
como PWA requiere HTTPS (GitHub Pages u otro hosting estático).

## Principio de privacidad

El dato que se comparte es solo el intervalo ocupado. El diseño objetivo:

- El título/descripción de un evento **nunca** es legible por otros usuarios;
  idealmente ni siquiera sube al servidor (queda en el dispositivo) o vive en
  una tabla con acceso solo para su dueño.
- Solo los amigos aceptados ven tus bloques ocupados; nadie más.
- Pausar el compartir y borrar la cuenta tienen que ser acciones de un toque.
- Lo pasado se borra en cliente y en servidor: QDD no es un historial.

Ojo: aunque el contenido sea opaco, el *patrón* de bloques revela rutinas
(turnos, sueño). Por eso el círculo es solo de amigos aceptados, no público.

## Sincronización entre amigos: Supabase (decidido el 2026-12-15)

Una PWA estática no puede sincronizar sola: hace falta un backend mínimo con
cuentas. Opciones valoradas (coste cero para un grupo de amigos):

| Opción | Pros | Contras |
|---|---|---|
| **Supabase** (recomendada) | Postgres + auth (magic link/Google) + Row Level Security gratis; open source y autoalojable si un día hace falta | Es un servicio externo; el plan gratis pausa proyectos inactivos |
| Firebase | Auth y sync en tiempo real muy fáciles | Propietario, lock-in, reglas de seguridad más opacas |
| Cloudflare Workers + D1 | Gratis y rápido | Auth hay que construirla a mano: más código y más riesgo |
| PocketBase autoalojado | Un binario, open source, control total | Necesita un servidor encendido 24/7 (coste o casa) |
| Sin servidor (exportar/importar códigos) | Privacidad máxima | La disponibilidad de tus amigos queda desactualizada: mata la idea |

### Esquema inicial (Supabase)

Borrador listo para ejecutar en `supabase/schema.sql`:

- `profiles(id, display_name)`
- `friendships(user_a, user_b, status)` — invitación por enlace/código, se
  acepta o se rechaza.
- `busy_blocks(id, owner_id, starts_at, ends_at)` — **sin título**. RLS: lo
  lee el dueño y sus amigos aceptados; lo escribe solo el dueño.
- `events(id, owner_id, title, starts_at, ends_at)` — privado, RLS solo dueño
  (o ni siquiera existe en servidor y el título vive en el dispositivo).
- Borrado programado: `delete from busy_blocks where ends_at < now()`.
- Horas en UTC (`timestamptz`), se pintan en la zona horaria de cada móvil.

El cálculo de huecos comunes se queda en el cliente: descarga los bloques
opacos de los amigos seleccionados para la ventana visible y resta intervalos,
igual que hace ya el prototipo.

## Hoja de ruta

1. ✅ Prototipo local: opacos, filtro, huecos comunes, cuadrícula semanal
   continua, purga de pasados.
2. ✅ Backend elegido: Supabase (plan gratuito). Esquema inicial en
   `supabase/schema.sql`.
3. ✅ Proyecto creado en Supabase y PWA conectada (login, amistades por
   código, sincronización). Pendiente de ejecutar `supabase/schema.sql` en el
   SQL Editor si aún no se ha hecho.
4. Recurrencias (turnos y rutinas semanales sin teclear cada semana).
5. Horario habitual de disponibilidad por persona (dormir no es "estar libre").
6. Grupos guardados ("los del curro", "la peña") además del filtro suelto.
7. Proponer plan desde un hueco común y que los demás confirmen.

## Decisiones abiertas

- ¿Qué significa QDD? (nombre provisional hasta que Javier lo confirme)
- Repo privado de momento; hacerlo público permitiría GitHub Pages gratis para
  que los amigos instalen la PWA desde un enlace. Alternativas de hosting
  gratuito con repo privado: Cloudflare Pages / Netlify.
- Login: ¿magic link por correo, Google, o código de invitación sin correo?
- ¿Los bloques recurrentes entran en la primera versión con servidor o después?
