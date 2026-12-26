# App Store listing (draft)

`{{APP_NAME}}` = the store name you pick ("MonoHabit" is taken). Character limits are Apple's.

## Fixed fields

| Field | Value |
|---|---|
| Bundle ID | `com.daniellizardo.monohabits` |
| SKU | `monohabit-ios` |
| Primary category | Health & Fitness |
| Secondary category | Productivity |
| Price | Free |
| Age rating | 4+ (no objectionable content) |
| Privacy policy URL | https://mono-habits.vercel.app/privacy.html |
| Support URL | https://mono-habits.vercel.app/support.html |
| Copyright | 2027 {{OPERATOR_NAME}} |
| Encryption | Uses only standard HTTPS → exempt (already set: `ITSAppUsesNonExemptEncryption = NO`) |

## App Privacy ("nutrition label")

- **Data used to track you:** none.
- **Data linked to you:**
  - Contact Info → Email Address — App Functionality
  - User Content → Other User Content (habits, history, milestones) — App Functionality
- No analytics, no advertising, no third-party SDKs.

## App Review notes

> Sign in with the demo account below; it contains sample habits and a year of history.
> Habits can be ticked on Today, in the home-screen widget, or via Siri ("Mark Workout done in {{APP_NAME}}").
> Account deletion: Settings → Danger zone → Delete account.
>
> Demo account: {{REVIEW_EMAIL}} / {{REVIEW_PASSWORD}}

---

## English (primary)

**Name (30):** `{{APP_NAME}}`

**Subtitle (30):** `Habit tracker, brutally simple` (30)

**Promotional text (170):**
Tick off your habits in one tap, right from the home screen. Streaks, heatmaps and a wall of milestones — in a bold, ink-on-paper design. Works offline.

**Keywords (100):**
`habit,tracker,streak,routine,goals,daily,heatmap,widget,discipline,checklist,minimal,journal,focus`

**Description:**
A habit tracker that gets out of your way. No feeds, no badges, no noise — just your habits, thick black lines and the colors you earn by showing up.

TICK IT OFF
• One tap to complete, swipe to skip or edit, long-press for more
• Habits on specific weekdays (gym Mon/Wed/Fri) — unscheduled days never count against you
• Log past days from the calendar
• Works offline: ticks sync when you're back online

WIDGETS & SIRI
• Interactive home-screen widget: complete habits without opening the app
• Lock-screen progress ring
• "Mark Workout done" with Siri or the Action button

SEE YOUR PROGRESS
• Week, month and year heatmaps in five palettes
• Current and best streak, completion rate, perfect days
• Per-habit history: streak, best run and a 20-week grid
• Year in review — a shareable card of your year

THE WALL
• Lay your big goals as bricks; the one you're building shows on Today

YOUR DATA, YOUR CALL
• Export everything as CSV, import from other trackers
• Delete your account and all data in one step
• No ads, no tracking

Light and true-black dark mode. Daily reminder that stays quiet once you're done.

**What's new (1.0):** First release on iPhone.

---

## Deutsch

**Untertitel:** `Gewohnheiten, radikal einfach` (29)

**Werbetext:**
Hake Gewohnheiten mit einem Tipp ab – direkt vom Home-Bildschirm. Serien, Heatmaps und eine Mauer aus Meilensteinen, in kräftigem Tinte-auf-Papier-Design. Funktioniert offline.

**Keywords:**
`gewohnheiten,tracker,routine,ziele,serie,täglich,heatmap,widget,disziplin,checkliste,minimal,fokus`

**Beschreibung:**
Ein Gewohnheitstracker, der dir nicht im Weg steht. Keine Feeds, keine Abzeichen, kein Lärm – nur deine Gewohnheiten, dicke schwarze Linien und die Farben, die du dir durch Dranbleiben verdienst.

ABHAKEN
• Ein Tipp zum Erledigen, Wischen zum Überspringen oder Bearbeiten
• Gewohnheiten an bestimmten Wochentagen (Gym Mo/Mi/Fr) – freie Tage zählen nie gegen dich
• Vergangene Tage im Kalender nachtragen
• Offline nutzbar: Häkchen werden später synchronisiert

WIDGETS & SIRI
• Interaktives Widget: Gewohnheiten abhaken, ohne die App zu öffnen
• Fortschrittsring auf dem Sperrbildschirm
• „Workout erledigt“ per Siri oder Aktionstaste

FORTSCHRITT SEHEN
• Wochen-, Monats- und Jahres-Heatmaps in fünf Farbpaletten
• Aktuelle und längste Serie, Erfolgsquote, perfekte Tage
• Verlauf pro Gewohnheit und ein teilbarer Jahresrückblick

DIE MAUER
• Große Ziele als Ziegelsteine; der aktuelle erscheint auf „Heute“

DEINE DATEN
• Export als CSV, Import aus anderen Trackern
• Konto und alle Daten mit einem Schritt löschen
• Keine Werbung, kein Tracking

**Neu in 1.0:** Erste Version für iPhone.

---

## Español

**Subtítulo:** `Hábitos, brutalmente simple` (27)

**Texto promocional:**
Marca tus hábitos con un toque, desde la pantalla de inicio. Rachas, mapas de calor y un muro de metas, con un diseño de tinta sobre papel. Funciona sin conexión.

**Palabras clave:**
`hábitos,rutina,racha,metas,diario,tracker,widget,disciplina,objetivos,checklist,minimalista,enfoque`

**Descripción:**
Un tracker de hábitos que no estorba. Sin feeds, sin medallas, sin ruido: solo tus hábitos, líneas negras gruesas y los colores que ganas siendo constante.

MÁRCALO
• Un toque para completar, desliza para saltar o editar
• Hábitos en días concretos (gym lun/mié/vie): los días libres nunca cuentan en contra
• Registra días pasados desde el calendario
• Funciona sin conexión: se sincroniza al volver

WIDGETS Y SIRI
• Widget interactivo: completa hábitos sin abrir la app
• Anillo de progreso en la pantalla de bloqueo
• "Marca Workout como hecho" con Siri o el botón de Acción

TU PROGRESO
• Mapas de calor semanales, mensuales y anuales en cinco paletas
• Racha actual y mejor racha, porcentaje de cumplimiento, días perfectos
• Historial por hábito y un resumen del año para compartir

EL MURO
• Coloca tus grandes metas como ladrillos; la actual aparece en Hoy

TUS DATOS
• Exporta a CSV, importa desde otros trackers
• Borra tu cuenta y todos los datos en un paso
• Sin anuncios, sin rastreo

**Novedades 1.0:** Primera versión para iPhone.

---

## Screenshots to take (6.9", 1320×2868 — iPhone Pro Max simulator)

1. Today — "Tick it off in one tap"
2. Widget preview — "Right from your home screen"
3. Trends (Year) — "See your year at a glance"
4. Habit stats sheet — "Every habit has a story"
5. The Wall — "Build toward big goals"
6. Today in dark mode — "True-black dark mode"

Demo data: `seed_demo.py`-style script (local server), never the production account.
