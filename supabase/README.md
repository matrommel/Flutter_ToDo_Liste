# Supabase für Matzo (Cloud-Sync)

Der Cloud-Sync ist optional. Ohne die Werte unten läuft die App rein lokal.

## 1. Projekt anlegen
1. Auf supabase.com ein neues Projekt anlegen (Free-Plan reicht).
2. **Region: Central EU (Frankfurt)** wählen. Nicht London oder Zürich (keine EU).
3. Den DPA (Auftragsverarbeitungsvertrag) abschließen: https://supabase.com/legal/dpa

Hinweis Free-Plan: Supabase pausiert Free-Projekte nach längerer Inaktivität.
Dann im Dashboard wieder starten.

## 2. Datenbank einrichten
Den Inhalt von `migrations/20261218000000_sync_schema.sql` im Dashboard unter
*SQL Editor* ausführen (oder mit der CLI: `supabase db push`).

Danach im Dashboard den Security Advisor prüfen, dass keine
Warnungen offen sind.

## 3. Anmeldung per E-Mail-Code
- Unter *Authentication*: Provider **Email** aktiv, „Confirm email“ an.
- Anonyme Anmeldung und alle anderen Provider aus.
- E-Mail-Vorlage *Magic Link* (unter *Authentication*): Den Text so ändern, dass der
  Code statt eines Links verschickt wird, z. B.:
  ```
  <h2>Dein Matzo-Code</h2>
  <p>{{ .Token }}</p>
  ```
  Das gleiche für die Vorlage *Confirm signup*.
- Für echten Betrieb einen eigenen SMTP-Server eintragen (der eingebaute ist stark
  limitiert).

## 4. App bauen
URL und *Publishable key* stehen in den Projekteinstellungen unter *API Keys*.
Der *secret / service_role key* gehört **nie** in die App.

```
flutter run \
  --dart-define=SUPABASE_URL=https://<projekt>.supabase.co \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
```

Tipp: Die Werte in eine nicht eingecheckte Datei legen und mit
`--dart-define-from-file=supabase.env.json` übergeben.

## 5. RLS-Tests
- Mit Supabase-CLI: `supabase test db`
- Ohne CLI (lokales Postgres 16 + pgTAP): `bash supabase/local/run_local.sh`
