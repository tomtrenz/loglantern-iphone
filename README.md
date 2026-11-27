# LogLantern for iPhone 🔦

Nativní iOS klient pro **Splunk**: přihlášení přes Splunk Management REST API, spuštění SPL dotazu
a zobrazení výsledků jako tabulka nebo graf.

iOS port Android aplikace [loglantern-android](https://github.com/tomtrenz/loglantern-android).
Návrh a rozhodnutí: [docs/PODKLADY.md](docs/PODKLADY.md) · Jak to funguje: [docs/JAK_TO_FUNGUJE.md](docs/JAK_TO_FUNGUJE.md).

## Funkce

- Přihlášení jménem a heslem (vytvoří Splunk token, heslo se neukládá) nebo vložením existujícího tokenu
- Token v Keychainu, kontrola expirace (JWT `exp`), automatické odhlášení při 401
- SPL editor, výběr časového rozsahu, průběh hledání, zrušení jobu
- Výsledky jako tabulka (detail události, sdílení) nebo graf:
  `stats … by …` → donut, `timechart …` → čárový graf
- Knihovna: uložené dotazy a historie hledání (SwiftData)
- Siri a Zkratky (App Intents): „Run *uložený dotaz* in LogLantern“ – spustí dotaz a řekne výsledek
- Čeština a angličtina (String Catalog)

## Tech stack

- Swift 6 (strict concurrency, výchozí izolace `MainActor`), Xcode 27, iOS 26+
- SwiftUI, `@Observable`, `TabView` s `Tab` API, `NavigationStack`
- SwiftData, Swift Charts (`SectorMark`, `LineMark`)
- `URLSession` async/await, `actor SplunkClient`, `Codable`
- Swift Testing
- Bez závislostí třetích stran

## Struktura

```
LogLantern/
├── App/                 LogLanternApp, SessionStore
├── Core/Splunk/         SplunkClient (actor), modely, JWT, SPL helpery
├── Core/Storage/        Keychain, SwiftData modely
└── Features/            Login, Search, Results, Library, Settings
LogLanternTests/         Swift Testing
```

## Build a testy

```bash
open LogLantern.xcodeproj
```

```bash
xcodebuild -project LogLantern.xcodeproj -scheme LogLantern -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

## Licence

MIT – viz [LICENSE](LICENSE).
