# Jak LogLantern pro iPhone funguje

Podklad k pochopení a obhajobě. Každá sekce odkazuje na soubor, kde se to v kódu děje.

---

## 1. Co aplikace dělá (jednou větou)

- Mobilní klient pro **Splunk**: přihlásím se k serveru, napíšu SPL dotaz, aplikace ho nechá Splunk spustit, počká na výsledek a ukáže ho jako **tabulku** nebo **graf**.
- Komunikuje přímo se **Splunk Management REST API** (port 8089), bez vlastního backendu.

```
iPhone (LogLantern)  ──HTTPS / REST, JSON──▶  Splunk :8089
   Login → token        POST /services/authorization/tokens
   Search → job         POST /services/search/jobs           → sid
   čekání               GET  /services/search/jobs/{sid}     → isDone, doneProgress
   výsledky             GET  /services/search/jobs/{sid}/results
```

---

## 2. Architektura – tři vrstvy

```
LogLantern/
├── App/        start aplikace, stav přihlášení       (LogLanternApp, SessionStore)
├── Core/       logika bez UI: síť, modely, úložiště  (SplunkClient, Keychain, SwiftData modely)
└── Features/   obrazovky, každá ve své složce         (Login, Search, Results, Library, Settings)
```

- **Core nezná UI.** `SplunkClient` vrací čistá data (`SearchResult`), neví nic o SwiftUI → dá se testovat bez simulátoru UI.
- **Features znají Core**, ne naopak.
- **Stav drží `@Observable` třídy** (`SessionStore`, `SearchModel`) – to je iOS ekvivalent Android ViewModelu se `StateFlow`.
  - View si vlastnost přečte → SwiftUI si zapamatuje závislost → při změně se View samo překreslí.
- **Žádný DI framework** (Android měl Hilt). Závislosti se předávají:
  - přes `.environment(session)` – sdílený stav přihlášení pro celou aplikaci,
  - přes `init` – např. `SearchView(model:client:)`.
  - Důvod: aplikace je malá, explicitní předávání je čitelnější a SwiftUI ho má vestavěné.
- **Žádné knihovny třetích stran** – vše je Apple SDK (SwiftUI, SwiftData, Swift Charts, Security, Foundation).

---

## 3. Start aplikace – kudy vede cesta

Soubor: [App/LogLanternApp.swift](../LogLantern/App/LogLanternApp.swift), [App/SessionStore.swift](../LogLantern/App/SessionStore.swift)

1. `LogLanternApp` vytvoří `SessionStore` a SwiftData kontejner (`.modelContainer(for: [SavedQuery, QueryHistoryEntry])`).
2. `SessionStore.init()` zavolá `restore()`:
   - zkusí načíst **token z Keychainu** a **adresu serveru z UserDefaults**,
   - pokud token má expiraci a ta už **vypršela** → odhlásí a nastaví hlášku „Platnost tokenu vypršela“,
   - jinak vytvoří `SplunkClient(baseURL:token:)`.
3. `RootView` se rozhoduje jediným `if`:
   - `session.client != nil` → `MainTabView` (karty Hledat / Knihovna / Nastavení),
   - jinak → `LoginView`.
4. Při prvním spuštění vloží 4 **ukázkové dotazy** do Knihovny (příznak `didInsertStarterQueries` v `@AppStorage`, aby se to nevložilo znovu).
   - Používají index `_internal`, který existuje na každém Splunku → fungují hned.

- Navigace: `TabView` s novým `Tab(...)` API, uvnitř každé karty vlastní `NavigationStack`.
- Přechod Login ↔ aplikace je **řízený stavem**, ne navigací: stačí změnit `session.client` a UI se přepne samo (s animací).

---

## 4. Přihlášení

Soubory: [Features/Login/LoginView.swift](../LogLantern/Features/Login/LoginView.swift), [App/SessionStore.swift](../LogLantern/App/SessionStore.swift), [Core/Splunk/SplunkClient.swift](../LogLantern/Core/Splunk/SplunkClient.swift)

### Adresa serveru – `ServerAddress.parse`
- Uživatel může napsat jen `splunk1.home.splnsito.cz`.
- Doplní se `https://` a port `8089`, odstraní koncové `/`.
- Nepovolí jiné schéma než http/https a prázdný host → chyba „Adresa serveru není platná“.

### Varianta A: jméno + heslo
1. Sestaví se hlavička **Basic auth** (`base64(user:heslo)`).
2. `POST services/authorization/tokens` s parametry:
   - `name` = uživatel (pro koho token je),
   - `audience` = `LogLantern iOS` (popis, ve Splunku je pak vidět, odkud token je),
   - `expires_on` = `+30d` (token platí 30 dní – Android expiraci nenastavoval),
   - `output_mode` = `json`.
3. Z odpovědi `entry[0].content.token` se vezme token.
4. **Heslo se nikam neukládá** – po přihlášení se pole vymaže.
- Podmínka na straně Splunku: zapnutá token autentizace a oprávnění `edit_tokens_own`.

### Varianta B: vložení existujícího tokenu
1. Token se ověří voláním `GET services/authentication/current-context` (Bearer token).
2. Odpověď vrátí jméno uživatele → zároveň ověření, že token platí.

### Uložení
- **Token → Keychain** ([Core/Storage/Keychain.swift](../LogLantern/Core/Storage/Keychain.swift))
  - šifrované systémové úložiště iOS,
  - `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` = čitelný až po prvním odemčení telefonu a **nepřenáší se** do zálohy na jiné zařízení.
- **Server, uživatel, expirace → UserDefaults** (nejsou tajné).
- **Expirace** se čte z tokenu: Splunk token je **JWT** (`hlavička.payload.podpis`), payload je base64url JSON s polem `exp` (Unix čas) → `JWT.expiry(of:)`.

### Odhlášení
- `signOut()` smaže token z Keychainu a expiraci, zahodí klienta → UI se samo vrátí na Login.
- Server a uživatel zůstanou předvyplněné pro další přihlášení.

---

## 5. Hledání – srdce aplikace

Soubory: [Features/Search/SearchModel.swift](../LogLantern/Features/Search/SearchModel.swift), [Features/Search/SearchView.swift](../LogLantern/Features/Search/SearchView.swift), [Core/Splunk/SplunkClient.swift](../LogLantern/Core/Splunk/SplunkClient.swift)

Splunk hledá **asynchronně**: nevrátí výsledek hned, ale založí *search job* a my se ptáme, jestli je hotový.

### Krok za krokem (`SplunkClient.search`)
1. **Úprava dotazu** – `SPL.normalized`:
   - REST API vyžaduje, aby dotaz začínal příkazem `search`; ve webovém UI to Splunk doplňuje sám.
   - Doplní se `search `, pokud tam není a dotaz nezačíná `|` (generující příkazy jako `| tstats`).
2. **Založení jobu** – `POST services/search/jobs`:
   - `search` = dotaz, `earliest_time` = např. `-24h`, `latest_time` = `now` (podle zvoleného časového rozsahu),
   - odpověď: `sid` (search ID).
3. **Čekání (polling)** – `GET services/search/jobs/{sid}`:
   - čte `isDone`, `isFailed`, `doneProgress` (0–1), `dispatchState`,
   - `doneProgress` se posílá do UI → progress bar s procenty,
   - interval se **zdvojnásobuje** 250 ms → 500 ms → 1 s → 2 s (max) = rychlá odezva u krátkých dotazů, nezahlcuje server u dlouhých,
   - `isFailed` → chyba s textem od Splunku (zpráva typu `FATAL`/`ERROR`),
   - **timeout 5 minut**.
4. **Výsledky** – `GET services/search/jobs/{sid}/results?count=1000`
   - limit 1000 řádků (Android měl `count=0` = vše, což může telefon zahltit).

### Zrušení
- Tlačítko Zrušit → `task.cancel()` (Swift structured concurrency).
- Zrušení se propíše do `Task.sleep` / `URLSession` → vyhodí `CancellationError`.
- Klient to zachytí a pošle Splunku `POST jobs/{sid}/control action=cancel` → **job se zastaví i na serveru**, nezůstane viset.

### Co dělá `SearchModel`
- Drží stav obrazovky: `spl`, `timeRange`, `isRunning`, `progress`, `result`, `errorMessage`.
- `run(...)`:
  - spustí `Task`, změří čas (`ContinuousClock`),
  - po úspěchu uloží výsledek, otevře obrazovku výsledků, **zapíše záznam do historie** (SwiftData),
  - chyba `unauthorized` (HTTP 401) → **automatické odhlášení** s hláškou „Relace už není platná“,
  - zrušení uživatelem se jako chyba nezobrazuje.

### Odesílání dat – `SplunkRequest`
- GET parametry jdou do URL, POST jako `application/x-www-form-urlencoded`.
- `formEncode` escapuje **přísně** – vše kromě `A–Z a–z 0–9 - . _ ~`.
  - Důležité pro SPL: `+`, `=`, `|`, `&` by jinak rozbily dotaz (`+` by se na serveru přečetlo jako mezera).
- Každý požadavek má `output_mode=json`, `Authorization` hlavičku a timeout 30 s.
- Vyhodnocení odpovědi:
  - 2xx → data,
  - 401 → `SplunkError.unauthorized`,
  - jinak → `SplunkError.server` s textem z `messages[]` od Splunku (uživatel vidí skutečný důvod, např. „Unknown search command“).

---

## 6. Výsledky – tabulka

Soubory: [Core/Splunk/SplunkModels.swift](../LogLantern/Core/Splunk/SplunkModels.swift), [Features/Results/ResultsView.swift](../LogLantern/Features/Results/ResultsView.swift)

### Dekódování JSONu (`Codable`)
- `fields` – Splunk vrací buď `["host", ...]`, nebo `[{"name":"host"}, ...]` → dekodér zvládne obojí.
- Hodnota pole (`FieldValue`):
  - text → `.single`,
  - **multivalue pole** (pole hodnot) → `.multi`, zobrazí se jako `a, b`,
  - číslo / bool → převede se na text.
- Stav jobu (`SplunkJobStatus`) čte `isDone` tolerantně: `true`, `1` i `"1"` (různé verze Splunku).

### Které sloupce ukázat (`SearchResult`)
- Splunk vrací i interní pole (`_bkt`, `_cd`, `_si`, `_serial`, …) → **skryjí se** všechna začínající `_`,
- výjimky: `_time` jde **první**, `_raw` **poslední**,
- v detailu události (`allFields`) jsou vidět všechna pole.

### Vykreslení
- Vlastní mřížka: `ScrollView` vodorovně i svisle + `LazyVStack` s **připnutou hlavičkou** (zůstává nahoře při scrollu).
  - Proč ne SwiftUI `Table`: na iPhonu (úzká obrazovka) ukáže jen první sloupec.
  - `Lazy` = vykreslují se jen viditelné řádky → plynulé i s 1000 řádky.
- Šířky: `_raw` 420 bodů, `_time` 190, ostatní 140; zebra pruhování.
- Klepnutí na řádek → **detail události** (sheet): všechna pole, kopírovatelný text, tlačítko Sdílet (`ShareLink`).

---

## 7. Výsledky – grafy

Soubory: [Features/Results/ChartData.swift](../LogLantern/Features/Results/ChartData.swift), [Features/Results/ResultsChartView.swift](../LogLantern/Features/Results/ResultsChartView.swift)

Logika (co vykreslit) je oddělená od vzhledu (jak vykreslit) → `ChartData` je čistá funkce a je otestovaná.

### Rozhodování
1. **Číselná pole** = neinterní pole, jejichž všechny vyplněné hodnoty jsou čísla.
2. Je ve výsledku `_time` a nějaké číselné pole? → **čárový graf v čase** (typicky `timechart`).
3. Jinak je číselné pole + nějaké textové? → **donut** (typicky `stats count by X`).
4. Jinak → „Není co vykreslit“ s nápovědou.
- Při otevření výsledků se automaticky zvolí **Graf**, pokud jde vykreslit, jinak **Tabulka**.

### Donut (`stats ... by ...`)
- Hodnota: pole `count`, pokud existuje, jinak první číselné.
- Popisek: všechna textová pole spojená `·` (funguje i pro `by host, source`).
- Stejné popisky se sečtou, nuly a záporné hodnoty se vynechají.
- Seřazeno sestupně, **max 8 výsečí** – zbytek se sloučí do „Ostatní“ (jinak je graf nečitelný).
- Swift Charts `SectorMark` s vnitřním poloměrem 60 % = donut.
- **Interakce**: `chartAngleSelection` – prst na výseči zvýrazní výseč, uprostřed se ukáže její název a hodnota (jinak „Celkem“).
- Pod grafem legenda: hodnota a procento.
- Oproti Androidu: tam byl ručně kreslený koláč na Canvasu a popisek = první ne-`count` sloupec.

### Čárový graf (`timechart`)
- `_time` se parsuje jako ISO 8601 s časovou zónou (`2026-11-27T12:00:00.000+01:00`).
- Každé číselné pole = jedna řada (např. `timechart count by sourcetype` → čára pro každý sourcetype).
- `LineMark` + `foregroundStyle(by:)` → barvy a legenda automaticky.

---

## 8. Knihovna – SwiftData

Soubory: [Core/Storage/QueryModels.swift](../LogLantern/Core/Storage/QueryModels.swift), [Features/Library/LibraryView.swift](../LogLantern/Features/Library/LibraryView.swift)

- **SwiftData** = Apple framework pro lokální databázi (nad SQLite), modely jsou obyčejné Swift třídy s makrem `@Model`.
- Dva modely:
  - `SavedQuery` – název, SPL, časový rozsah, datum vytvoření,
  - `QueryHistoryEntry` – SPL, rozsah, kdy, počet výsledků, doba trvání.
- Enum `TimeRange` se ukládá jako text (`timeRangeRaw`) – jednoduché a odolné vůči změnám.
- **Zápis**: `modelContext.insert(...)` – ukládá se automaticky (autosave).
- **Čtení**: `@Query(sort: ...)` přímo ve View → seznam se **sám aktualizuje**, když přibude záznam (např. po dokončení hledání).
- Mazání: swipe nebo tlačítko Upravit; v Nastavení „Smazat historii“ (`delete(model:)` smaže vše najednou).
- Klepnutí na dotaz → načte se do karty Hledat a přepne se na ni.
- Proč to dává smysl: SPL se na mobilu píše špatně → uložené dotazy jsou hlavní mobilní přidaná hodnota.

---

## 9. Moderní Swift concurrency (Swift 6)

Na tohle se u obhajoby pravděpodobně zeptají.

- **Swift 6 language mode** = kompilátor **při překladu** hlídá datové závody (data races). Co se přeloží, nemá souběžný přístup ke sdíleným datům.
- **Výchozí izolace `MainActor`** (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`):
  - veškerý kód běží na hlavním vlákně, pokud neřeknu jinak,
  - UI v iOS stejně musí běžet na hlavním vlákně → nejbezpečnější výchozí stav.
- **`actor SplunkClient`**:
  - actor = typ, ke kterému přistupuje vždy jen jeden úkol najednou,
  - síť a dekódování JSONu běží **mimo hlavní vlákno** → UI se při hledání nezasekne.
- **`nonisolated` modely** (`SplunkJobStatus`, `SearchResult`, …):
  - jsou to neměnné struktury (`let`) a `Sendable` = bezpečně se předávají mezi vlákny,
  - `nonisolated` = nepatří hlavnímu vláknu, takže je actor může dekódovat.
- **async/await** místo callbacků: kód čtu shora dolů jako synchronní, `await` = místo, kde se může čekat.
- **Progress z actoru do UI**: callback typu `@Sendable @MainActor (Double) -> Void` – kompilátor zaručí, že se UI aktualizuje na hlavním vlákně.
- **Zrušení**: kooperativní – `Task.checkCancellation()` a `Task.sleep` reagují na `cancel()`.
- Android ekvivalent: Kotlin coroutines + `viewModelScope` + `delay` → u nás `Task` + `Task.sleep(for:)`.

---

## 10. Bezpečnost

- **Heslo se neukládá** – použije se jednou na vytvoření tokenu.
- **Token v Keychainu**, jen na tomto zařízení, ne v záloze.
- **Token má expiraci 30 dní**; aplikace ji kontroluje při startu, při 401 odhlásí.
- **Jen HTTPS s platným certifikátem**:
  - iOS **App Transport Security** (ATS) ve výchozím stavu nepustí nešifrované HTTP ani neplatný certifikát,
  - na rozdíl od Androidu **není žádný SSL bypass** (Android v debug buildu věřil všem certifikátům a Google Play Protect ho kvůli tomu hlásil),
  - náš Splunk má certifikát od Let's Encrypt → není co obcházet.
- Tokeny se nikde nelogují.
- Poctivě – co zatím chybí:
  - při odhlášení se token **nesmaže na serveru** (zůstane ve Splunku do expirace),
  - self-signed certifikáty nejsou podporované (navrženo „důvěřuj při prvním použití“ s pinováním otisku, viz `PODKLADY.md`),
  - zámek aplikace přes Face ID.

---

## 11. Čeština a angličtina

Soubor: [Localizable.xcstrings](../LogLantern/Localizable.xcstrings)

- **String Catalog** (`.xcstrings`) = moderní náhrada `Localizable.strings`, jeden JSON soubor pro všechny jazyky.
- Klíče jsou anglické texty přímo v kódu: `Text("Sign in")` → v češtině „Přihlásit se“.
  - SwiftUI `Text("...")` bere řetězec automaticky jako lokalizační klíč.
  - Mimo UI se používá `String(localized: "...")` (chybové hlášky).
- Kompilátor texty z kódu sám vytahuje (`SWIFT_EMIT_LOC_STRINGS`) → nic se nezapomene.
- **České plurály**: „1 výsledek / 2 výsledky / 5 výsledků“ – String Catalog má varianty `one / few / many / other`.
- Jazyk se řídí nastavením telefonu; v Nastavení aplikace je odkaz do systémového nastavení jazyka aplikace.

---

## 12. Projekt a build

- Xcode projekt [LogLantern.xcodeproj](../LogLantern.xcodeproj) – dva targety:
  - `LogLantern` (aplikace), `LogLanternTests` (testy).
- **Synchronizované složky** (Xcode 16+): projekt neobsahuje seznam souborů, bere vše ze složky → žádné konflikty v `project.pbxproj` při přidání souboru.
- Klíčová nastavení:
  - iOS 26+, Swift 6, `MainActor` jako výchozí izolace, „approachable concurrency“,
  - bundle ID `cz.splnsito.mrthom.loglantern` (stejné jako Android),
  - `Info.plist` se generuje z build settings (žádný ručně psaný soubor),
  - ikona převzatá z Android verze, barvy: zelená paleta ve stylu klasického Splunku (`App/Theme.swift` + barvy v `Assets.xcassets`, každá má světlou i tmavou variantu; ve světlém režimu tmavě zelená kvůli kontrastu, v tmavém limetková).

---

## 13. Testy – Swift Testing

Soubor: [LogLanternTests/SplunkParsingTests.swift](../LogLanternTests/SplunkParsingTests.swift)

- **Swift Testing** = nový testovací framework (`@Test`, `#expect`, `#require`, `@Suite`), nástupce XCTestu.
  - `#expect(a == b)` při selhání ukáže obě hodnoty,
  - parametrizované testy: jeden test, víc vstupů (`arguments:`).
- 14 testů, 5 skupin:
  - **Request helpery**: doplnění `search`, parsování adresy serveru, escapování formuláře, čtení expirace z JWT.
  - **Dekódování JSONu**: token, stav jobu, výsledky s multivalue a skrytými poli, chybové zprávy.
  - **Grafy**: `stats` → seřazené výseče, >8 výsečí → „Ostatní“, `timechart` → řady s časem, surové události → nelze vykreslit.
  - **Shrnutí pro Siri**: zmíní jen top 3 hodnoty.
  - **Siri entity**: ID uloženého dotazu je pokaždé stejné (SwiftData v paměti, `isStoredInMemoryOnly`).
- Netestované automaticky: UI a skutečná komunikace se Splunkem (ověřuje se ručně v simulátoru).

```bash
xcodebuild -project LogLantern.xcodeproj -scheme LogLantern -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

---

## 14. Android vs. iOS – srovnání

| Oblast | Android | iOS |
|---|---|---|
| Jazyk | Kotlin | Swift 6 |
| UI | Jetpack Compose, Material3 | SwiftUI |
| Stav | ViewModel + StateFlow | `@Observable` |
| DI | Hilt | `environment` + `init` |
| Síť | Retrofit + OkHttp + Gson | `URLSession` + `Codable` |
| Async | Coroutines | async/await, `actor`, `Task` |
| Token | EncryptedSharedPreferences | Keychain |
| Nastavení | DataStore | UserDefaults |
| Graf | ruční Canvas koláč | Swift Charts donut + čárový |
| Navigace | Navigation Compose + bottom bar | `TabView` + `NavigationStack` |
| Testy | JUnit (jen šablona) | Swift Testing, 14 testů |
| SSL | bypass v debug buildu | jen platné certifikáty |
| Navíc | – | přihlášení tokenem, časový rozsah, zrušení jobu, uložené dotazy, historie, detail události, CZ/EN, Siri/Zkratky |

---

## 15. Pravděpodobné otázky u obhajoby

- **Proč actor a ne obyčejná třída?**
  Síťový klient běží mimo hlavní vlákno; actor zaručí, že k jeho stavu nepřistoupí dva úkoly zároveň, a kompilátor to ověří.
- **Proč polling a ne jedno volání?**
  Splunk hledá asynchronně, dlouhý dotaz trvá minuty. Polling ukazuje průběh a umí se zrušit. (Existuje i blokující `exec_mode=oneshot`, ale bez průběhu a zrušení.)
- **Proč se heslo neukládá?**
  Stačí token; když telefon někdo získá, heslo nevyčte. Token má omezenou platnost a jde ve Splunku zneplatnit.
- **Co když token vyprší během používání?**
  Splunk vrátí 401 → `SplunkError.unauthorized` → `SearchModel` zavolá `signOut` s hláškou → zobrazí se Login.
- **Proč SwiftData a ne Core Data / UserDefaults?**
  SwiftData je moderní nástupce Core Data, modely jsou čistý Swift a `@Query` se sám aktualizuje. UserDefaults je na seznamy záznamů nevhodný.
- **Proč limit 1000 řádků?**
  Paměť a plynulost na telefonu; pro velké objemy se na mobilu používá agregace (`stats`).
- **Jak se brání rozbití SPL při odeslání?**
  Přísné URL escapování formuláře (`+` → `%2B` atd.), ověřené testem.
- **Proč vlastní tabulka místo `Table`?**
  `Table` se na iPhonu zúží na jeden sloupec; vlastní mřížka scrolluje oběma směry a drží hlavičku.
- **Jak to funguje bez internetu / se špatným serverem?**
  `URLSession` vyhodí chybu, ta se ukáže uživateli (`localizedDescription`); aplikace nespadne.
- **Jak Siri ví, které dotazy existují?**
  `SavedQueryEntityQuery` je čte ze SwiftData a `updateAppShortcutParameters()` jí po každé změně řekne nové názvy.
- **Proč sdílený `ModelContainer`?**
  Intent běží ve stejném procesu jako UI; jeden kontejner = stejná data a historie se v Knihovně hned ukáže.

---

## 16. Siri a Zkratky – App Intents

Soubory: [Features/Siri/](../LogLantern/Features/Siri/), [Features/Results/ResultSummary.swift](../LogLantern/Features/Results/ResultSummary.swift)

- **App Intents** = framework, kterým aplikace nabízí akce systému: Siri, Zkratky, Spotlight, akční tlačítko.
- **Co umíme**: „*Run Errors by component in LogLantern*“ → Siri spustí uložený dotaz, řekne výsledek a ukáže kartičku s top 5 hodnotami.
  - Příklad odpovědi: „Interní události podle sourcetype: 31 výsledků. Nejvíc: splunkd 325 172, splunkd_access 15 724 a …“

### Tři části
1. **`SavedQueryEntity`** (`AppEntity`) – uložený dotaz tak, jak ho vidí Siri: id, název, SPL, časový rozsah.
   - id = SwiftData `persistentModelID` zakódovaný jako text (JSON se **seřazenými klíči**, jinak by se id pokaždé lišilo – na to přišel test).
   - **`SavedQueryEntityQuery`** (`EntityStringQuery`) – Siri se jím ptá: „jaké dotazy existují“ (`suggestedEntities`), „najdi podle id“ a „najdi podle vysloveného názvu“ (`entities(matching:)`).
2. **`RunSavedQueryIntent`** (`AppIntent`) – samotná akce:
   - parametr `query`; když chybí, Siri se zeptá „Který uložený dotaz?“,
   - `perform()` vezme token z Keychainu (`SessionStore.storedClient()`), spustí hledání (timeout 25 s – Siri nečeká věčně),
   - zapíše záznam do historie (sdílený `AppModelContainer`),
   - vrátí **dialog** (co Siri řekne, `ResultSummary.spoken`) a **snippet** (SwiftUI kartička).
   - Nepřihlášený uživatel / vypršený token → srozumitelná chyba „Nejdřív otevřete LogLantern a přihlaste se“.
3. **`LogLanternShortcuts`** (`AppShortcutsProvider`) – fráze, které fungují **bez nastavování** hned po instalaci:
   - „Run \<dotaz\> in LogLantern“, „Check \<dotaz\> in LogLantern“, „Ask LogLantern about \<dotaz\>“, „Run a saved query in LogLantern“,
   - každá fráze musí obsahovat název aplikace,
   - české verze v `AppShortcuts.xcstrings` (Zkratky, Spotlight; zda Siri rozumí česky, záleží na verzi iOS a jazyku Siri).
   - `updateAppShortcutParameters()` se volá při startu a po uložení / smazání dotazu → Siri zná aktuální názvy.

### Concurrency detail
- Entity a query jsou `nonisolated struct` (systém je volá mimo hlavní vlákno), metody pracující se SwiftData jsou `@MainActor`.
- Intent je izolovaný na `MainActor` (má měnitelný `@Parameter`), `perform()` je `@MainActor` – stejné jako v Apple ukázkách.

---

## 17. Co by šlo dál

- Smazání tokenu na serveru při odhlášení (`DELETE services/authorization/tokens`).
- Self-signed certifikáty s potvrzením otisku (TOFU pinning).
- Face ID zámek, více Splunk serverů.
- Widget s výsledkem uloženého dotazu (WidgetKit nad stejným intentem).
- Stránkování výsledků místo limitu 1000.
- UI testy a integrační test proti testovacímu Splunku.
