# RPM LEARN pe varianta gratuită: pași de instalare

Stare: candidat testat local, cu date fictive. Nu este instalat nicăieri. Nu folosiți date reale până la avizul juridic și GDPR.

## Ce face

- Cursantul, profesorul și angajatorul intră fiecare cu contul lui și văd doar ce le permite rolul.
- Progresul se păstrează în Supabase, nu în browser.
- Browserul nu poate citi sau scrie direct în tabele. Folosește numai funcțiile `public.rpm_*`, care verifică identitatea și rolul.
- Angajatorul vede starea lecției, progresul, timpul și validarea. Nu vede răspunsurile și exercițiile de vorbire.
- Demonstrația existentă din `product/` rămâne neschimbată.

## Instalare

1. **Supabase:** creați un proiect gratuit într-o regiune din UE.
2. **Conturi:** în Authentication, opriți înregistrarea liberă (Allow new users to sign up). Creați utilizatorii `cursant@rpm-demo.test`, `profesor@rpm-demo.test` și `angajator@rpm-demo.test`, fiecare cu altă parolă.
3. **Baza de date:** în SQL Editor rulați, în ordine, `infra/postgres/001_rpm_schema.sql`, `infra/supabase/003_supabase_free_rpc.sql` și `infra/supabase/010_demo_seed.sql`. Nu rulați fișierele `tests_*`. Nu adăugați schema `rpm` la schemele expuse prin API.
4. **Cloudflare Pages:** legați repository-ul și setați:
   - comanda de build: `node tools/build-cloudflare-pages.mjs`
   - directorul publicat: `dist`
   - variabilele `RPM_SUPABASE_URL` și `RPM_SUPABASE_PUBLISHABLE_KEY` (cheia publică; build-ul refuză cheia secretă)
5. **Backup pe Synology:** copiați `infra/backup/rpm-backup.env.example` în afara repository-ului, completați-l și programați zilnic `rpm-backup.sh`. Rulați lunar `rpm-restore-check.sh`. Păstrați parola de criptare și într-un loc separat de NAS.

## Limite cunoscute

- Supabase Free are 500 MB și oprește proiectul după o săptămână fără activitate. Nu include backup automat.
- Backupul acoperă datele cursului, nu și conturile din Supabase Auth. După o pierdere totală, conturile trebuie recreate și legate din nou.
- Nu se înregistrează sunet. Butonul de vorbire trimite doar o cerere de verificare. Stocarea privată a înregistrărilor este etapa următoare.
- Există o singură lecție. Vocea este cea a browserului.
- Răspunsurile și timpul vin din browserul cursantului. Serverul verifică ordinea, identitatea și un plafon de timp, dar datele nu sunt dovadă legală de prezență.
- Raportul angajatorului se actualizează la acțiunea profesorului, nu automat.
- Ștergerea datelor la cerere se face încă manual, de administrator.

## Teste

`.github/workflows/supabase-free-candidate.yml` rulează migrațiile, izolarea rolurilor, tot traseul în Chromium și backupul cu restaurare. Autentificarea și API-ul sunt simulate local peste funcțiile SQL reale. Comportamentul pe un proiect Supabase găzduit se verifică după instalare.
