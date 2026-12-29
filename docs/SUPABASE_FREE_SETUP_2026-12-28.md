# RPM LEARN pe varianta gratuită: pași de instalare

Stare: candidat de test, cu date fictive. Nu folosiți date reale până la avizul juridic și GDPR.

## Ce face

- Cursantul, profesorul și angajatorul intră fiecare cu contul lui și văd doar ce le permite rolul.
- Progresul se păstrează în Supabase, nu în browser.
- Browserul nu poate citi sau scrie direct în tabele. Folosește numai funcțiile `public.rpm_*`, care verifică identitatea și rolul.
- Angajatorul vede starea lecției, progresul, timpul și validarea. Nu vede răspunsurile și exercițiile de vorbire.
- Serverul notează răspunsurile, calculează progresul și pune data validării. Browserul nu poate declara o lecție terminată.
- Serverul măsoară timpul de lucru cu ceasul lui. Pagina trimite doar semnalul că lecția este deschisă și folosită. Timpul se adună numai când urmează un răspuns, cel mult 5 minute pentru un răspuns, iar pauzele nu se numără.
- Profesorii și administratorii se conectează în doi pași, cu o aplicație de autentificare. La organizațiile demo pasul este opțional. Cine l-a activat are nevoie de el de fiecare dată.
- Cursantul are o listă de lecții. Ciornele se deschid numai la organizațiile demo.
- După 30 de minute fără activitate, utilizatorul este scos din cont.
- Demonstrația existentă din `product/` rămâne neschimbată.

## Instalare

1. **Supabase:** creați un proiect gratuit într-o regiune din UE.
2. **Conturi:** în Authentication, opriți înregistrarea liberă (Allow new users to sign up). Creați utilizatorii `cursant@rpm-demo.test`, `profesor@rpm-demo.test` și `angajator@rpm-demo.test`, fiecare cu altă parolă.
3. **Baza de date:** în SQL Editor rulați, în ordine, `infra/postgres/001_rpm_schema.sql`, `infra/supabase/003_supabase_free_rpc.sql`, `infra/supabase/004_server_authority.sql`, `infra/supabase/005_lesson_catalog.sql`, `infra/supabase/006_time_mfa_lessons.sql`, `infra/supabase/007_draft_lessons.sql` și `infra/supabase/010_demo_seed.sql`. Nu rulați fișierele `tests_*`. Nu adăugați schema `rpm` la schemele expuse prin API.
4. **Cloudflare Pages:** legați repository-ul și setați:
   - comanda de build: `node tools/build-cloudflare-pages.mjs`
   - directorul publicat: `dist`
   - variabilele `RPM_SUPABASE_URL` și `RPM_SUPABASE_PUBLISHABLE_KEY` (cheia publică; build-ul refuză cheia secretă)
5. **Backup pe Synology:** păstrați cele trei fișiere `.sh` din `infra/backup/` în același director. Copiați `infra/backup/rpm-backup.env.example` în afara repository-ului, completați-l și programați zilnic `rpm-backup.sh`. Rulați lunar `rpm-restore-check.sh`. Păstrați parola de criptare și într-un loc separat de NAS.

## Actualizarea unei instalări existente

Rulați întâi 006 și 007 în SQL Editor, apoi publicați site-ul nou. Site-ul vechi funcționează cu baza nouă, dar site-ul nou nu funcționează cu baza veche. Timpul lucrat înainte de 006 nu apare în măsurătoarea serverului.

## Profesorul și-a pierdut telefonul

Verificați întâi cine cere resetarea. Apoi rulați în SQL Editor, cu adresa lui de email:

```sql
DELETE FROM auth.mfa_factors WHERE user_id = (SELECT id FROM auth.users WHERE email = 'adresa@exemplu.ro');
```

La următoarea conectare, profesorul activează din nou al doilea pas.

## Limite cunoscute

- Supabase Free are 500 MB și oprește proiectul după o săptămână fără activitate. Nu include backup automat.
- Backupul acoperă datele cursului, nu și conturile din Supabase Auth. După o pierdere totală, conturile trebuie recreate și legate din nou, iar funcțiile trebuie reinstalate din fișierele SQL. Reconstrucția completă nu a fost testată.
- Cine controlează tot NAS-ul are și parola de criptare, și parola bazei de date. Copia parolei din alt loc ajută la recuperare, nu împotriva acestui caz.
- Nu se înregistrează sunet. Butonul de vorbire trimite doar o cerere de verificare și funcționează numai la organizațiile marcate `is_demo`. Stocarea privată a înregistrărilor este etapa următoare.
- Există o singură lecție aprobată și șase ciorne în `product/cloud/lessons/drafts.mjs`, scrise după obiectivele ghidului profesorului AR-245. Un profesor trebuie să le verifice înainte de aprobare. Vocea este cea a browserului, iar lecțiile nu au încă imagini.
- Timpul de lucru este măsurat de server, dar nu este dovadă de prezență. Serverul nu poate ști cine stă la tastatură, iar un program care răspunde în locul cursantului poate aduna timp, însă nu mai mult decât a trecut în realitate.
- Dacă cineva are parola unui profesor care nu a activat încă al doilea pas, îl poate activa pe telefonul lui. Profesorul trebuie să îl activeze imediat după primirea contului.
- Raportul angajatorului se actualizează la acțiunea profesorului, nu automat.
- Ștergerea datelor la cerere se face încă manual, de administrator.

## Teste

`.github/workflows/supabase-free-candidate.yml` rulează migrațiile, izolarea rolurilor, tot traseul în Chromium și backupul cu restaurare. Autentificarea și API-ul sunt simulate local peste funcțiile SQL reale. Comportamentul pe un proiect Supabase găzduit se verifică după instalare.

Verificarea de securitate din 29.12.2026 (ChatGPT, pe commitul 8f4a16e) a dus la fișierele 004 și 005. Fișierul 006 adaugă autentificarea în doi pași și timpul măsurat de server; nu a trecut încă prin verificarea ChatGPT. Rămân deschise: înregistrările audio și reconstrucția completă după o pierdere totală.
