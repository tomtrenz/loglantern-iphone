# LogLantern iPhone – podklady k diskusi

> **Rozhodnuto (2026-11-27):** iOS 26+, čeština + angličtina, bundle ID `cz.splnsito.mrthom.loglantern`, GitHub `tomtrenz/loglantern-iphone` (public). Splunk má platný certifikát Let's Encrypt → TOFU pinning odpadá. V MVP navíc uložené dotazy, historie (SwiftData) a časový rozsah.

## 1. Co dělá Android verze (zdroj pravdy pro port)

Kotlin + Jetpack Compose, MVVM, Hilt, Retrofit/OkHttp. Cca 2 500 řádků, 6 obrazovek.

| Obrazovka | Co dělá |
|---|---|
| Splash | Zkontroluje, jestli je uložený token → Dashboard / Login |
| Login | Base URL (`https://host:8089`), uživatel, heslo → vytvoří Splunk token |
| Dashboard | Rozcestník (prakticky prázdný) |
| Tabulka | Textové pole se SPL, spustí search, ukáže výsledky v tabulce |
| Koláčový graf | SPL typu `stats count by X` → custom Canvas pie chart |
| Nastavení | Zobrazí URL, uživatele, expiraci tokenu, logout |

Navigace: spodní lišta (Dashboard / Tabulka / Graf / Nastavení).

### Splunk REST API, které používá

| Volání | Endpoint | Auth |
|---|---|---|
| Vytvoření tokenu | `POST services/authorization/tokens` (`name`, `audience=LogParser`, `type=static`, `output_mode=json`) | Basic (user:heslo) |
| Spuštění searche | `POST services/search/jobs` (`search`, `output_mode=json`) → `sid` | Bearer token |
| Stav jobu | `GET services/search/jobs/{sid}?output_mode=json` → `isDone`, `isFailed`, `doneProgress`, `resultCount` | Bearer |
| Výsledky | `GET services/search/jobs/{sid}/results?output_mode=json&count=0` → `results[]`, `fields[]` | Bearer |

Flow searche: vytvořit job → pollovat stav (interval + timeout) → stáhnout výsledky.
Expirace tokenu se čte z JWT payloadu (`exp`). Heslo se **neukládá**, jen URL + token.

### Známé slabiny Android verze (neopakovat)

- **SSL bypass** – debug build věří všem certifikátům a hostname (Play Protect to hlásil jako harmful).
- Dashboard nemá obsah.
- Graf bere první ne-`count` sloupec jako label – křehké.
- Dotazy se nikam neukládají (žádná historie / oblíbené).
- `ApiServiceFactory.create()` při každém volání.
- Expirace tokenu se jen zobrazí, při 401 se nic neděje.

## 2. Návrh iOS architektury (aktuální Swift)

Bez DI frameworku a bez knihoven třetích stran – moderní SwiftUI to nepotřebuje.

```
LogLantern/
├── App/            LogLanternApp.swift, AppModel (@Observable, session stav)
├── Core/
│   ├── Splunk/     SplunkClient (actor), endpointy, Codable modely, SplunkError
│   ├── Security/   KeychainStore, TrustStore (důvěra k self-signed certifikátu)
│   └── JWT.swift   dekódování exp
├── Features/
│   ├── Login/      LoginView
│   ├── Search/     SearchView + SearchModel (@Observable) – editor SPL, průběh jobu
│   ├── Results/    ResultsTableView, ResultsChartView (Swift Charts)
│   └── Settings/   SettingsView
└── Tests/          Swift Testing – parsování JSON, JWT, mapování na graf
```

| Android | iOS ekvivalent |
|---|---|
| ViewModel + StateFlow | `@Observable` třída + `@State` ve View |
| Hilt | `@Environment` / prostá injekce přes init |
| Retrofit + OkHttp + Gson | `URLSession` async/await + `Codable` |
| Interceptor (Bearer) | metoda v `actor SplunkClient`, která sestaví `URLRequest` |
| EncryptedSharedPreferences | Keychain (`kSecClassGenericPassword`) |
| DataStore | `@AppStorage` (URL, uživatel) |
| Navigation Compose + bottom bar | `TabView { Tab(...) }` + `NavigationStack` |
| Canvas pie chart | Swift Charts `SectorMark` (donut, `angularInset`, výběr výseče) |
| Polling s `delay` | `Task.sleep(for:)` + `Task` cancellation |
| JUnit | Swift Testing |

Swift 6 strict concurrency: `SplunkClient` jako `actor`, modely `Sendable`, UI modely `@MainActor`.

### Self-signed certifikáty (Splunk 8089 je má skoro vždy)

Místo slepého bypassu: **trust-on-first-use**. Při prvním připojení `URLSessionDelegate`
zachytí server trust, aplikace ukáže otisk certifikátu (SHA-256) a uživatel ho potvrdí.
Otisk se uloží do Keychainu a dál se pinuje jen tento certifikát. Bezpečné a projde App Review.

## 3. Funkcionalita – návrh rozsahu

### MVP (parita s Androidem) – cíl dnešní session
1. Login (URL, user, heslo) → vytvoření tokenu, uložení do Keychainu
2. TOFU potvrzení certifikátu
3. Search obrazovka: SPL editor, spuštění, progress bar (`doneProgress`), zrušení
4. Výsledky: tabulka (dynamické sloupce z `fields`) – přepínač Tabulka / Graf
5. Graf: automatická detekce numerického sloupce + label sloupce, donut přes Swift Charts
6. Nastavení: info o připojení, expirace tokenu, logout (smazat token z Keychainu)

### Rozšíření (iOS „přidaná hodnota") – na diskusi
- **Uložené dotazy / historie** (SwiftData) – na mobilu se SPL píše špatně, oblíbené dotazy jsou klíčové
- **Časový rozsah** (`earliest_time` / `latest_time`) – picker „posledních 15 min / 24 h / 7 dní“
- **Sloupcový / časový graf** pro `timechart` (Swift Charts `BarMark` / `LineMark`)
- **Detail události** – tap na řádek → celý `_raw` s kopírováním a sdílením
- **Face ID** zámek aplikace (LocalAuthentication)
- **Widget** s výsledkem uloženého dotazu (WidgetKit + App Intents)
- **Siri / Shortcuts**: „Spusť dotaz Chyby za hodinu" (App Intents)
- **Více Splunk serverů** (profily)
- **Live Activity** pro dlouho běžící search
- Liquid Glass vzhled (iOS 26+ systémové komponenty to dají samy)

## 4. Odhad: zvládneme to za 40 minut?

**MVP ano**, pokud:
- je k dispozici dostupná Splunk instance pro test (URL + účet), nebo se spokojíme s mock daty,
- vynecháme rozšíření ze sekce 3.

Orientační plán:

| Min | Krok |
|---|---|
| 0–5 | Xcode projekt (iOS 26 target), struktura, Keychain |
| 5–15 | `SplunkClient` actor + Codable modely + TOFU delegate |
| 15–22 | Login + session stav + Nastavení |
| 22–32 | Search + polling + tabulka |
| 32–37 | Graf (Swift Charts) |
| 37–40 | Testy, build v simulátoru, commit |

Rizika: síťová dostupnost Splunku ze simulátoru, certifikát, formát odpovědí konkrétní verze Splunku.

## 5. Otázky k rozhodnutí

1. **Minimální iOS** – navrhuji **iOS 26** (nejnovější SwiftUI API, Liquid Glass, `Tab` API). OK?
2. **Testovací Splunk** – máme instanci dostupnou z Macu? Jinak začneme s mock klientem.
3. **Self-signed** – TOFU pinning, nebo jen podporovat validní certifikáty?
4. **Token** – vytvářet nový Splunk token (jako Android, potřebuje oprávnění `edit_tokens_own`),
   nebo umožnit i vložení existujícího tokenu? (Doporučuji obojí – vložení tokenu je jednodušší.)
5. **Které rozšíření** ze sekce 3 chceš v první verzi? (Tip: uložené dotazy + časový rozsah.)
6. **Jazyk UI** – čeština, angličtina, nebo String Catalog s oběma?
7. **Bundle ID** – např. `cz.splnsito.mrthom.loglantern` jako Android?
8. **GitHub** – založit `tomtrenz/loglantern-iphone` jako public, nebo private? (`gh` CLI tu není nainstalované.)
