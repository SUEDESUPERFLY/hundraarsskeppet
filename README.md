# Livet på Hundraårsskeppet

Ett gemensamt skepp där alla spelare delar samma klocka: en timme i verkligheten är ett dygn ombord. Den som loggar ut lever vidare på rutin tills hen kommer tillbaka. Sololäget finns i samma fil och fungerar även utan databas.

- `index.html` – hela spelet (Three.js), publiceras via GitHub Pages.
- `vendor/` – bibliotek och typsnitt som spelet använder, med licenser. Spelet hämtar inget från andra webbplatser än den här och Supabase.
- `integritet.html` – integritetspolicyn, som även Google Play länkar till.
- `android/` – Android-appen, ett skal som visar spelet från GitHub Pages.
- `.github/workflows/android.yml` – bygger AAB och test-APK när `android/` ändras.
- `.github/workflows/hall-vaken.yml` – dagligt livstecken till databasen och gallring av gammal chatt.
- `supabase/` – databasen: tabeller med RLS och funktioner som all åtkomst går genom.

SQL-filerna körs i den här ordningen: `schema.sql`, `chat.sql`, `chat_privat.sql`, `stangt_skepp.sql`, `radera_figur.sql`, `vuxenkontroll.sql`, `genomgang_2026_12.sql`.

Uppladdningsnyckeln för Google Play ska aldrig ligga i det här repot.
