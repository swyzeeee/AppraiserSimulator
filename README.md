# Appraiser Simulator — wersja na GitHub Pages + Supabase

Gra działa w całości w przeglądarce (statyczne pliki), a konta, klejnoty, skiny, kody i ranking trzyma **Supabase**.

```
index.html            gra (jeden plik)
config.js             tu wpisujesz URL i klucz anon swojego projektu Supabase
supabase/schema.sql   cała baza: tabele, zabezpieczenia, funkcje
.nojekyll             wyłącza przetwarzanie Jekyll na GitHub Pages
```

## 1. Supabase (≈10 minut)

1. Załóż projekt na supabase.com (darmowy plan wystarczy).
2. **SQL Editor → New query** → wklej całą zawartość `supabase/schema.sql` → **Run**. Można uruchomić ponownie bez szkody (skrypt jest idempotentny).
3. **Authentication → Providers → Email**:
   - **Confirm email: WYŁĄCZ** (gracze logują się samym nickiem i hasłem, nie mają prawdziwego e-maila),
   - **Minimum password length: 8**.
4. **Authentication → Sign In / Providers**: wyłącz **Allow anonymous sign-ins** i zostaw tylko Email.
5. **Authentication → Attack Protection**: włącz **Prevent use of leaked passwords** (Pro) oraz **CAPTCHA** (Cloudflare Turnstile / hCaptcha) — chroni przed botami zakładającymi tysiące kont. Uwaga: z CAPTCHA trzeba dopisać token do `signUp`/`signIn` w grze; bez niej ogranicza Cię tylko limit Supabase na rejestracje z jednego IP (Authentication → Rate Limits).
6. **Project Settings → API**: skopiuj **Project URL** i klucz **anon / publishable**.
7. **Database → Advisors → Security Advisor**: powinien nie pokazywać błędów dla schematów `public`/`private`.

## 2. Konfiguracja gry

W `config.js` wpisz:

```js
SUPABASE_URL: "https://TWOJ-PROJEKT.supabase.co",
SUPABASE_ANON_KEY: "klucz anon / publishable",
EMAIL_DOMAIN: "players.appraiser-sim.app"   // to samo co 'email_domain' w schema.sql (tabela private.config)
```

**Klucz „anon" jest publiczny z założenia** — każdy go zobaczy w kodzie strony i to jest w porządku, bo baza nie ufa przeglądarce (patrz niżej). **Nigdy** nie wpisuj tu klucza `service_role` / `secret`.

## 3. GitHub Pages

Wrzuć zawartość tego folderu do repozytorium → **Settings → Pages → Deploy from branch → main / (root)**.
Gra otworzy się pod `https://TWOJ-LOGIN.github.io/NAZWA-REPO/`.

## Jak to jest zabezpieczone

| Zagrożenie | Obrona |
|---|---|
| Wyciągnięcie haseł | Hasłami zajmuje się wyłącznie Supabase Auth (bcrypt, hasz w schemacie `auth`, niedostępnym z API). Tabele gry nie mają żadnej kolumny z hasłem. Przeglądarka nie dostaje nawet hasza. |
| Odczyt danych innych graczy | Wszystkie tabele gry są w schemacie `private` (nieudostępnionym przez API), mają włączone RLS bez żadnej polityki, a rolom `anon` i `authenticated` odebrano uprawnienia. Z przeglądarki nie da się zrobić `select`/`insert`/`update` na żadnej tabeli. |
| Ranking ujawnia za dużo | Funkcja `get_leaderboard` zwraca tylko: pozycję, nick, klejnoty, wygrane, liczbę skinów. Żadnych ID, e-maili ani dat. E-mail konta to sztuczny `nick@players.appraiser-sim.app`. |
| Oszustwa w grze | Klejnoty, wygrane, skiny i losowanie skrzynek liczy serwer (`open_crate`, `finish_game`…). Zmiana zmiennych w konsoli przeglądarki nic nie zmienia w bazie. Wygrana liczy się tylko jeśli sesja gry trwała ≥ 90 s (`min_game_seconds`), max 30 gier/godz. |
| Zgadywanie kodów | W bazie leżą tylko hasze kodów (SHA-256), nie same kody. Kody mają datę ważności, limit użyć i są jednorazowe na konto. Po 8 błędnych próbach w 10 minut funkcja blokuje kolejne. |
| Ataki przez funkcje SQL | Wszystkie funkcje: `SECURITY DEFINER` + `set search_path = ''`, sprawdzają `auth.uid()`, a `anon` może wywołać tylko `nick_available`. |
| Wstrzyknięcie skryptu na stronę | Nicki wyświetlane są przez `textContent`; w `index.html` jest nagłówek Content-Security-Policy (skrypty tylko z siebie i z jsDelivr, połączenia tylko do `*.supabase.co`). |

## Kody promocyjne (wygasają same)

W **SQL Editorze** (jako właściciel projektu; gracze nie mają do tego dostępu):

```sql
-- kod, klejnoty, czy daje wszystkie skiny, max użyć, data wygaśnięcia, notatka
select private.add_code('LATO2026', 10, false, 100, now() + interval '7 days', 'akcja lato');
select private.add_code('MOJDEV',  999, true,  1,   null, 'tylko dla mnie');   -- 1 użycie, bez wygaśnięcia

-- wyłączenie kodu:
update private.codes set active = false
 where code_hash = encode(extensions.digest('appraiser|LATO2026','sha256'),'hex');
```

Gracz wpisuje kod w menu **Wpisz kod**; wielkość liter i znaki specjalne nie mają znaczenia.

## Ograniczenia (uczciwie)

- **Brak odzyskiwania hasła.** Konto nie ma prawdziwego e-maila, więc nikt (włącznie z Tobą) nie przywróci zapomnianego hasła. Możesz je ustawić ręcznie: Supabase → Authentication → Users → konto → *Send/Update password*. Jeśli chcesz odzyskiwanie, trzeba dodać prawdziwy e-mail przy rejestracji.
- **Rozgrywka biegnie w przeglądarce.** Serwer pilnuje ekonomii (klejnoty, skrzynki, kody, czas gry), ale nie widzi, jak gracz gra: zdeterminowany oszust może wysłać „wygrałem" po 90 s. Skutek to co najwyżej 1 klejnot na ≥ 90 s i max 30 gier/godz. Pełna ochrona wymagałaby uruchamiania logiki gry na serwerze.
- **Ten backend był testowany na lokalnym Postgresie 16** z atrapą Supabase Auth (testy bezpieczeństwa SQL + gra z prawdziwym klientem). Nie był jeszcze uruchamiany na prawdziwym projekcie Supabase — po wdrożeniu zrób próbną rejestrację i grę.
- `supabase-js` ładuje się z jsDelivr w ustalonej wersji (2.45.4). Jeśli chcesz zero zewnętrznych zależności, pobierz plik `supabase.min.js` do repo i zmień znacznik `<script>` w `index.html`.
- Darmowy projekt Supabase usypia się po tygodniu bez ruchu (pierwsze wejście potem trwa dłużej).
