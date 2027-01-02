<div align="center">
  <img src="docs/assets/keykey-logo.png" alt="KeyKey for macOS Logo" width="108" height="108" />
  <h1>KeyKey for macOS</h1>
  <p>
    <strong>The classic KeyKey typing soul, reborn natively for macOS.</strong><br />
    <strong>Cantonese-focused while shipping a complete 12-mode Traditional Chinese IME suite</strong>: continuous <strong>Smart Cantonese</strong>, <strong>Blended Mixed</strong>, <strong>RelaxHK</strong>, <strong>NewYale</strong>, <strong>Quick &amp; Cangjie (3rd Gen &amp; 5th Gen HK)</strong>, <strong>5-Stroke</strong>, <strong>Orthodox Hanyu Pinyin (HK Traditional)</strong>, <strong>Smart &amp; Traditional Phonetic</strong>, and 1-click <strong><code>.cin</code> import</strong> — all powered by an instant, 100% offline <strong>pure-Rust</strong> engine.
  </p>

  <table>
    <tr>
      <td align="center">
        🖥️🐧 <strong>Available Across macOS, Windows 11 &amp; Ubuntu Linux!</strong> Need Windows or Linux? Get <strong><a href="https://github.com/keithligh/KeyKeyWin">KeyKey for Windows 11 (<code>KeyKeyWin</code>) →</a></strong> &nbsp;|&nbsp; <strong><a href="https://github.com/keithligh/KeyKeyLinux">KeyKey for Ubuntu (<code>KeyKeyLinux</code>) →</a></strong><br />
        <sub>Same pure-Rust engine, 12 input methods, <code>.plist</code> settings &amp; SQLite user phrase database across all three platforms &nbsp;·&nbsp; Powered by <a href="https://github.com/keithligh/NewYale"><strong>NewYale</strong></a></sub>
      </td>
    </tr>
  </table>

  <p>
    <sub>KeyKeyMac created by <strong>Keith Li</strong>, follow me on <a href="https://www.linkedin.com/in/keithlihk/">LinkedIn</a> or <a href="https://keithli.com">keithli.com</a></sub>
  </p>

  <p>
    <a href="README.md"><strong>繁體中文</strong></a> &nbsp;|&nbsp; <strong>English</strong>
  </p>

  <p>
    <a href="https://github.com/keithligh/KeyKeyMac/releases/latest"><img src="docs/assets/badge-release.svg" alt="Release v1.2.1" height="24" /></a>
    <a href="https://github.com/keithligh/KeyKeyMac"><img src="docs/assets/badge-star-en.svg" alt="GitHub: Star This Project" height="24" /></a>
    <a href="#download-and-install"><img src="docs/assets/badge-platform.svg" alt="macOS 13+: Apple Silicon and Intel" height="24" /></a>
    <a href="#input-methods-and-everyday-shortcuts"><img src="docs/assets/badge-hk.svg" alt="Input Methods: Cantonese, Quick, Cangjie, Mixed, 5-Stroke, Hanyu Pinyin, Phonetic, .cin" height="24" /></a>
    <a href="#under-the-hood-systems-architecture"><img src="docs/assets/badge-rust.svg" alt="Core Engine: Pure Rust, 0 Crates" height="24" /></a>
    <a href="#privacy-and-clean-room-mit-licensing"><img src="docs/assets/badge-privacy.svg" alt="Privacy: Offline IME, 0 Telemetry" height="24" /></a>
    <a href="LICENSE.txt"><img src="docs/assets/badge-license.svg" alt="License: MIT" height="24" /></a>
    <a href="README.md"><img src="docs/assets/badge-lang-zh.svg" alt="README: 繁體中文" height="24" /></a>
  </p>

  <p>
    <a href="#already-built-in-popular-features-at-a-glance"><strong>Built-In Features</strong></a> &nbsp;·&nbsp;
    <a href="#download-and-install"><strong>Download &amp; Install</strong></a> &nbsp;·&nbsp;
    <a href="#orthodox-hanyu-pinyin-aligned-with-hong-kong-education-standards"><strong>Hanyu Pinyin (HK Education)</strong></a> &nbsp;·&nbsp;
    <a href="#windows-ubuntu-editions-and-newyale-ecosystem"><strong>Windows, Ubuntu &amp; NewYale</strong></a> &nbsp;·&nbsp;
    <a href="#our-story">Our Story</a> &nbsp;·&nbsp;
    <a href="#visual-tour">Visual Tour</a> &nbsp;·&nbsp;
    <a href="#input-methods-and-everyday-shortcuts">Input Methods</a> &nbsp;·&nbsp;
    <a href="#why-keykeymac-stands-apart">Why KeyKeyMac</a> &nbsp;·&nbsp;
    <a href="#under-the-hood-systems-architecture">Architecture</a> &nbsp;·&nbsp;
    <a href="#privacy-and-clean-room-mit-licensing">Licensing</a> &nbsp;·&nbsp;
    <a href="#building-and-testing-from-source">Build</a> &nbsp;·&nbsp;
    <a href="#support-keykeymac">Support</a> &nbsp;·&nbsp;
    <a href="#author">Author</a>
  </p>

  <br />
  <img src="docs/assets/hero-showcase.png" alt="KeyKeyMac Native AppKit UI Showcase: Floating Status Bars, Smart Cantonese Light &amp; Classic KeyKey Purple 10-Key Candidates, 18-Category Symbol Picker, and NewYale Reverse Lookup" width="100%" />
</div>

<br />

## Already Built In: Popular Features at a Glance

KeyKeyMac is **Cantonese-focused while delivering a complete 12-mode Traditional Chinese IME suite**. The everyday features users ask about most are already built into the shared Windows, macOS, and Ubuntu Linux pure-Rust core and ready out of the box:

1. **All 12 Traditional Chinese Input Methods + Custom `.cin` Import:** Alongside **Smart Cantonese**, **Blended Mixed**, **RelaxHK**, and **NewYale**, KeyKey natively ships first-class **Quick 3 & Quick 5 (HK)**, **Cangjie 3 & Cangjie 5 (HK)**, **5-Stroke**, **Orthodox Hanyu Pinyin (HK Traditional)**, **Smart & Traditional Phonetic (Bopomofo)**, and 1-click **custom `.cin` table import** — no need to choose between Cantonese and classic shape or phonetic IMEs.
2. **Type English, Output Chinese & Cantonese:** Open `KeyKeyPreferences` → **Preferences → General** (or **Cangjie / Quick**) and enable **"English-to-Cantonese/Traditional translation candidates (e.g. `but → 但係`, `forget → 唔記得`, `lift → 𨋢`)"**. Once enabled, it works seamlessly across **Quick, Cangjie, Smart Cantonese, Hanyu Pinyin, and 5-Stroke** (`apple → 蘋果`, `forget → 唔記得`, `but → 但係`, `lift → 𨋢`, badged with `· 英譯`, with `Enter` committing raw English), backed by **2,000+ built-in entries** plus **custom English word-table import** (`CustomEnglishTranslation.txt`).
3. **Blended Mixed Mode (`BlendedMixed`, badge `混`):** Type without switching modes across dual-code **Cangjie 3 + Cangjie 5 (HK)** (including post-exact 3-to-4-key prefix completions and dynamic remaining-radical hints like `喿 (+木)`), continuous spoken **Cantonese**, **English translations**, and seamless **URLs, emails, and ASCII tokens** (`www.gov.hk`, `gpt4`, `12:30`; press `Enter` for raw English).
4. **Associated Phrases & Opt-In Spacebar Page-Cycling (`v1.1.4`):** Enable **"Enable Associated Phrases (Shift + 1..9)"** under **Preferences → General** (or **Cangjie / Quick**) to get **Cantonese Everyday (Default)** and **Traditional Written Chinese** lexicons, **custom phrase-table import** (`CustomAssociatedPhrases.txt`), and opt-in **"Space cycles associated phrase pages (multi-page)"** (`AssociatedPhraseSpacePages`: multi-page lists cycle and wrap on `Space`, while single-page popups still dismiss cleanly and pass `Space` through).
5. **Inline Cantonese Jyutping + Tone Annotations (`v1.1.4`):** Enable **"Show Cantonese Jyutping + tone next to candidates (e.g. `hoeng1 gong2`)"** under **Preferences → Cantonese** (`ShowCantonesePronunciation`). Works across **all 5 Smart Cantonese romanization schemes** (NewYale, Yale, Sidney Lau, EduHK, and LSHK Jyutping) in both vertical and horizontal candidate layouts, with context-aware **homograph disambiguation** (`行`: `haang4` vs `hong4`) and **compound changed-tone (`pinjam`) readings** (`阿爸阿媽` → `aa3 baa4 aa3 maa1`).
6. **Conflict-Free Shortcuts & Native macOS Spaces Support:** Optional shortcuts (`Shift` and `Caps Lock` Chinese/English toggles, **"Shift while composing outputs typed English"**, backtick `` ` `` One-Key, `Ctrl + Option + S`, and `Ctrl + Option + G`) are all **opt-in and off by default** so they never interfere with IDE Double-Shift or Markdown/terminal workflows, paired with native macOS multi-Desktop (**Spaces**) tracking across the Floating Status Bar and all candidate and auxiliary panels.

---

## Our Story

**KeyKeyMac is built out of love — bringing the sister edition of [`KeyKeyWin`](https://github.com/keithligh/KeyKeyWin) and [`KeyKeyLinux`](https://github.com/keithligh/KeyKeyLinux) natively to Apple Silicon and Intel Macs.** For nearly two decades, countless people loved classic KeyKey, not for gimmicks or bloat, but because it stayed out of your way: instant response, a clean floating bar, thoughtful candidate ordering, and effortless `.cin` tables that felt like second nature.

It is also built to **preserve the living art of 「我手寫我口」 (*writing directly as we speak*)** for Cantonese speakers. Expressing everyday spoken Cantonese naturally (`唔該晒`, `喺邊度`, `屋企`, `傾偈`) is a cherished part of Hong Kong and Cantonese culture. While remaining a complete Traditional Chinese IME suite (Quick, Cangjie, 5-Stroke, Phonetic, and custom `.cin`), KeyKeyMac puts natural continuous Cantonese first so Cantonese speakers can write in their own voice effortlessly across macOS.

**Built clean-room from the ground up, not a fork, for the next 20+ years.** KeyKeyMac shares the zero-dependency pure-Rust linguistic engine (`EngineRust/`) and `"KKLM2026"` zero-copy memory-mapped lexicon with `KeyKeyWin` and `KeyKeyLinux`, paired with native macOS `InputMethodKit` (`IMKServer` / `IMKInputController`), non-activating AppKit panels, a 9-tab SwiftUI/AppKit Preferences app, and macOS inbox `libsqlite3.dylib` WAL storage.

<p align="center">
  <a href="https://github.com/keithligh/KeyKeyMac"><img src="docs/assets/star-banner-en.svg" alt="Star KeyKeyMac on GitHub to help more Cantonese and Traditional Chinese users discover it" width="100%" /></a>
</p>

---

## Fast, Familiar, Cantonese-First Traditional Chinese Suite

- **Type Cantonese the way Hong Kong actually speaks:** Write full multi-syllable phrases naturally in **Smart Cantonese** (**NewYale** multi-habit default, **Yale**, **Sidney Lau (`劉錫祥`)**, **EduHK (`教院拼音`)**, and **LSHK Jyutping** always last), switch to Keith Li's bundled personal **RelaxHK Cantonese (`鬆馳耶魯`)** `.cin` (`11,671` entries), or use the bundled multi-habit **NewYale Cantonese (`新耶魯`)** single-character `.cin` (from [`keithligh/NewYale`](https://github.com/keithligh/NewYale)).
- **Every Hong Kong & classic KeyKey mode ready out of the box:** Switch instantly between classic **Quick 3 (`速成三代`)**, **Cangjie 3 (`倉頡三代`)**, **Quick 5 (HK)**, **Cangjie 5 (HK)**, **Mixed (`BlendedMixed`, badge `混`: Cangjie + Cantonese + English translation)**, **5-Stroke (`五筆畫`)** (simultaneous `hspnz` + `wsadz` + Apple/HK `jklui`, plus opt-in G6/T5 `uiojkl` and G6 one-handed Numpad modes), **Orthodox Hanyu Pinyin (`漢語拼音`)**, **Smart Phonetic (`好打注音`)**, and **Traditional Phonetic**, with an opt-in global **English-to-Cantonese/Traditional translation** toggle (`but → 但係`, `forget → 唔記得`, `lift → 𨋢`, plus custom `CustomEnglishTranslation.txt` import) in **Preferences → General**, preserving authentic Hong Kong Traditional glyphs (`裏`, `着`, `羣`, `啓`, `峯`, `污`, `衞`, `綫`, `邨`, `滙`, `恒`, `麪`, `菓`, `鈎`) and HKSCS Plane-2 characters (`𨋢`) with zero Private Use Area "tofu" boxes.
- **1-Click `.cin` custom tables:** Import UTF-8, UTF-16, or Big5/CP950 `.cin` tables in **Preferences → Generic** (or open `.cin` files directly with `KeyKeyPreferences.app`) with live dynamic candidate ordering.
- **Native Universal macOS (`arm64` + `x86_64`), 100% offline IME engine:** Crisp Retina rendering in *macOS System Auto*, *Light*, *Dark*, or *Classic KeyKey Purple Dark* across Safari, Chrome, Notes, VS Code, JetBrains IDEs, and Terminal, with **zero cloud typing calls, zero telemetry, zero ads, and 100% macOS ↔ Windows ↔ Ubuntu `.plist` & SQLite compatibility**.

---

## Orthodox Hanyu Pinyin Aligned with Hong Kong Education Standards

While KeyKeyMac remains Cantonese-first with **Smart Cantonese (`NewYale`)** untouched as its default, KeyKeyMac also bundles a standalone, first-class Traditional Chinese **Hanyu Pinyin (`漢語拼音`, badge `拼`)** input method. Offered humbly as a clean-room open-source contribution, it aims to give Hong Kong students, teachers, schools, and everyday macOS users a calm, accurate, fully offline way to type Hong Kong Traditional Chinese using orthodox Putonghua Hanyu Pinyin.

- **Faithful to the *Scheme of Hanyu Pinyin* (`《漢語拼音方案》`):** Full-syllable (`全拼`) input for single characters and standard 2-to-4-syllable vocabulary, with segmented Pinyin preedit and progressive prefix commit. Enforces strict `v` for `ü` (`nv → 女`, `lv → 綠`, `nve → 虐`, `lve → 略`, distinct from `nu`/`lu`, while `j/q/x/y` follow standard `ju/qu/xu/yu`), supports the `'` syllable divider (`xi'an → 西安`, `qi'e → 企鵝`), pairs `1–9` direct selection with `Tab` live tone cycling by default, and includes an opt-in **Numeric Tone Keys (`1–5`)** drill mode in **Preferences → Pinyin / Phonetic** (covering textbook `一`/`不` tone sandhi). Initial-only shortcuts and fuzzy-accent crutches are intentionally omitted so typing steadily reinforces standard initials, finals, tones, and Traditional character recognition.
- **Hong Kong Education Putonghua Readings & Traditional Glyph Standards:** Built exclusively from SHA-256-verified permissive open-source datasets (Unicode 16.0.0 `Unihan.zip` and `OpenCC` `HKVariants`), following Putonghua standard pronunciation (`kTGHZ2013` / *Putonghua Pronunciation Table for Variant-Reading Words*, e.g. `laji → 垃圾`, `xingqi → 星期`, `qi'e → 企鵝`, `weifeng → 微風`, `woniu → 蝸牛`, `baokuo → 包括`, `yeti → 液體`) and Hong Kong Education Bureau reference Traditional forms (`kHKGlyph` / *List of Graphemes of Commonly-Used Chinese Characters* and *Hong Kong Chinese Lexical Lists for Primary Learning*, e.g. `衞生`, `麪包`, `裏面`, `温暖`, `路線`, reading-split `着` vs `著`, plus everyday Hong Kong vocabulary such as `邨`, `埗`, `鰂`, `八達通`, and `課室`) alongside Hong Kong corner quotation marks (`「 」` / `『 』`).
- **Ready Out of the Box Across KeyKeyMac:** Integrated across the macOS Menu Bar Input Menu, Floating Status Bar, `Ctrl + \` switching, **Preferences → Pinyin / Phonetic**, **Reverse Lookup: Hanyu Pinyin** (displaying complete Tones 1–4 and neutral-tone diacritics), One-Key `` `p<pinyin> `` lookup, and the **User Phrase Editor** (`Hanyu Pinyin` mode), 100% offline with zero telemetry or ads, suitable for both home and classroom Macs.

---

## Download and Install

> [!TIP]
> **Also using Windows 11 or Ubuntu Linux?** Native sister editions are available for all three desktop OSes: **[Get KeyKey for Windows 11 (`keithligh/KeyKeyWin`) →](https://github.com/keithligh/KeyKeyWin)** &nbsp;|&nbsp; **[Get KeyKey for Ubuntu (`keithligh/KeyKeyLinux`) →](https://github.com/keithligh/KeyKeyLinux)** (100% compatible `.plist` settings & SQLite user phrase database).

**macOS 13 Ventura or later (Universal: Apple Silicon `arm64` & Intel `x86_64`):**

| Package | Description |
| :--- | :--- |
| **[`KeyKeyMac-1.2.1.pkg`](https://github.com/keithligh/KeyKeyMac/releases/download/v1.2.1/KeyKeyMac-1.2.1.pkg)** | **Recommended:** Native macOS Installer package (installs to `~/Library/Input Methods/KeyKey.app` and auto-registers `KeyKey` in Input Sources) |
| [`KeyKeyMac-1.2.1-Universal.dmg`](https://github.com/keithligh/KeyKeyMac/releases/download/v1.2.1/KeyKeyMac-1.2.1-Universal.dmg) | Universal Disk Image bundling `KeyKeyMac-1.2.1.pkg`, `Uninstall KeyKeyMac.command`, `README`, and License Notices |
| [All Releases (`v1.2.1`)](https://github.com/keithligh/KeyKeyMac/releases/latest) | Release notes & [`SHA256SUMS.txt`](https://github.com/keithligh/KeyKeyMac/releases/download/v1.2.1/SHA256SUMS.txt) (SHA-256 verification digests) |

### 3-Step macOS Setup

1. **Download & run `KeyKeyMac-1.2.1.pkg`** (or open `KeyKeyMac-1.2.1-Universal.dmg` and double-click `KeyKeyMac-1.2.1.pkg`).
   > **Note on macOS Gatekeeper (Unsigned Open-Source Builds):** Community builds compiled without a paid Apple Developer ID certificate are ad-hoc signed. If macOS displays *"cannot be opened because Apple cannot check it for malicious software"* or *"cannot verify developer"*, either:
   > - **Right-click (Control-click)** `KeyKeyMac-1.2.1.pkg` → **Open**, or click **Open Anyway** in **System Settings → Privacy & Security**, or
   > - Clear the browser download quarantine flag in Terminal after verifying `SHA256SUMS.txt`:
   >   ```bash
   >   xattr -dr com.apple.quarantine ~/Downloads/KeyKeyMac-1.2.1*
   >   ```
2. **Complete the Installer Wizard:** Installs `KeyKey.app` into `~/Library/Input Methods/KeyKey.app` (cleaning any legacy `/Library/Input Methods/KeyKey.app`) and automatically registers **KeyKey** in your macOS Input Sources.
3. **Switch to KeyKey:** Press **`⌃Space`** (`Control + Space`) or the **Globe (`🌐`)** key. If **KeyKey** does not appear immediately in the menu bar, add it once under **System Settings → Keyboard → Text Input → Input Sources → Edit… → `+` → Chinese, Traditional → KeyKey**, or log out and back in once.

### How to Update & Clean Uninstall

- **In-App Update Check:** Click `⚙` on the Floating Status Bar (or the menu bar Input Menu) → **Check for Updates…**, or open **Preferences → About → Check for Updates**. `KeyKeyPreferences.app` queries GitHub Releases over HTTPS only when clicked against the build-time pinned channel (`Tools/release-channel.conf`); project-signed builds first verify the detached Ed25519 `KeyKeyMac-UpdateAuth.json` statement (public keys pinned at build time, 1–2 keys for staged rotation), then strictly enforce `SHA256SUMS.txt`, channel/tag/version/installer-name, and SHA-256 bindings before staging, and require an explicit **Open Installer** click. Builds without a pinned key (`unsigned-unkeyed`) refuse unverified updates honestly instead of falling back to checksum-only trust and direct users to manual `SHA256SUMS.txt` verification or building from source; key custody, signing, and rotation are in [`docs/KEY_CUSTODY.md`](docs/KEY_CUSTODY.md). Upgrades preserve 100% of `~/Library/Application Support/KeyKey` (app-managed data uses `0700` directories / `0600` files including SQLite sidecars).
- **Clean Uninstall:** Double-click **`Uninstall KeyKeyMac.command`** inside the `.dmg` (or run `"./Packaging/macOS/Uninstall KeyKeyMac.command"`). It unregisters `KeyKey` from Carbon Text Input Sources, removes `~/Library/Input Methods/KeyKey.app` (and any legacy `/Library/Input Methods/KeyKey.app`), forgets the installer receipt, and preserves `~/Library/Application Support/KeyKey` by default unless you confirm deletion (or pass `--purge-user-data`).

---

## Windows, Ubuntu Editions and NewYale Ecosystem

| Companion Repository | Platform / Role | Why It Pairs with KeyKeyMac |
| :--- | :--- | :--- |
| **[`keithligh/KeyKeyWin`](https://github.com/keithligh/KeyKeyWin)** | **Windows 11 Native Edition** (`x64` &amp; `WOW64 x86` TSF + Direct2D) | Also use a Windows PC, or sharing KeyKey with friends and teammates on Windows? **[KeyKeyWin](https://github.com/keithligh/KeyKeyWin)** is the flagship Windows 11 sister edition sharing the exact same zero-crate pure-Rust engine, `"KKLM2026"` zero-copy lexicon, 12 built-in input methods, `.plist` preferences, and `SmartMandarinUserData.db` SQLite WAL user phrases (`~/Library/Application Support/KeyKey` ↔ `%APPDATA%\KeyKey`). |
| **[`keithligh/KeyKeyLinux`](https://github.com/keithligh/KeyKeyLinux)** | **Ubuntu Linux Native Edition** (Ubuntu 24.04+ `amd64` &amp; `arm64` `.deb`, IBus + GTK 3 + Cairo) | Also use an Ubuntu Linux desktop, workstation, or Apple Silicon Ubuntu VM? **[KeyKeyLinux](https://github.com/keithligh/KeyKeyLinux)** (KeyKey for Ubuntu) keeps 100% parity across typing rules, themes, and user phrase storage (`~/Library/Application Support/KeyKey` ↔ `~/.local/share/KeyKey`). |
| **[`keithligh/NewYale`](https://github.com/keithligh/NewYale)** | **新耶魯 (`NewYale`) Cantonese Romanization &amp; `.cin`** (`27,050` characters + HKSCS) | **[NewYale](https://github.com/keithligh/NewYale)** was clean-room designed **specifically to power the KeyKey family (`KeyKeyWin`, `KeyKeyMac`, and `KeyKeyLinux`)** — driving both continuous **Smart Cantonese** (as its default romanization scheme) and the bundled **`NewYale.cin`** single-character mode with offline dynamic frequency learning. Type Cantonese naturally the way Hong Kongers actually spell — uniting **Cantonese Yale**, **HK ID-card &amp; street-sign English** (`gwaan` / `kwan` / `guan` → `關`), **Sidney Lau**, **EduHK**, **Guangdong**, and 1-hop spoken **`懶音`** without typing tone numbers `1–6`. |

---

## Visual Tour

Every screenshot below is captured directly from KeyKeyMac's production **AppKit / CoreText** `InputMethodKit` typing overlays and **SwiftUI** `KeyKeyPreferences.app` at Retina resolution.

### Native On-Screen Tools & macOS Menu Bar Indicators

<p align="center">
  <img src="docs/assets/imk-tools-showcase.png" alt="KeyKeyMac 46-Key QWERTY Punctuation Keypad, Dark Appearance Symbol Picker, Horizontal Classic Candidate Bar, and macOS Light/Dark Retina Menu Bar Indicators" width="100%" />
</p>

<p align="center">
  <sub><strong>Top:</strong> 46-key QWERTY Screen Punctuation Keypad (<code>Ctrl + Option + ,</code>) &amp; Dark Appearance 18-category Symbol Picker (<code>Ctrl + Option + .</code>) · <strong>Middle:</strong> Horizontal Classic Candidate Bar · <strong>Bottom:</strong> Crisp Retina Light &amp; Dark menu bar template icon and mode indicators (<code>粵 鬆 耶 速 倉 混 筆 拼 注 A 全 簡</code>).</sub>
</p>

### Preferences & Customization (`KeyKeyPreferences.app`)

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/prefs-cantonese.png" alt="KeyKeyPreferences Smart Cantonese Settings Tab" width="100%" /><br />
      <sub><strong>Smart Cantonese (<code>智慧粵語</code>):</strong> NewYale (default) / Yale / Sidney Lau / EduHK / Jyutping, Hong Kong lazy-sound fuzzy mergers, initial abbreviations &amp; configurable <code>Space</code> key.</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/prefs-cangjie.png" alt="KeyKeyPreferences Cangjie and Quick 5 and 3 Settings Tab" width="100%" /><br />
      <sub><strong>Cangjie &amp; Quick (<code>5代 / 3代</code>):</strong> Independent Hong Kong Gen 5 and Classic Gen 3 settings, paired <code>*</code> / <code>?</code> wildcards, punctuation width &amp; HKSCS non-Big5 support.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/prefs-generic-cin.png" alt="KeyKeyPreferences Unified Generic and Custom .cin Tab" width="100%" /><br />
      <sub><strong>Generic Shape &amp; Custom <code>.cin</code> Manager:</strong> Built-in RelaxHK, NewYale &amp; HK shape modules alongside 1-click <code>.cin</code> import, auto-compose fidelity &amp; dynamic MRU frequency ranking.</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/prefs-appearance.png" alt="KeyKeyPreferences Appearance and Live Candidate Preview Tab" width="100%" /><br />
      <sub><strong>Appearance &amp; Live Preview:</strong> Switch between macOS System Auto, Light, Dark, and Classic KeyKey Purple themes, vertical/horizontal candidates, custom colors &amp; live typing sandbox.</sub>
    </td>
  </tr>
</table>

---

## Input Methods and Everyday Shortcuts

### 12 Built-In Input Methods + Unlimited Custom `.cin` Tables

| Input Method | Badge | Highlights & Key Capabilities |
| :--- | :---: | :--- |
| **Smart Cantonese** | `粵` | Continuous multi-syllable Viterbi engine supporting **NewYale** multi-habit (default), **Yale**, **Sidney Lau**, **EduHK**, and **LSHK Jyutping** (always last); built-in 1-hop spoken lazy-sound tolerance in NewYale; live `1–9, 0` selection; progressive phrase selection; opt-in inline Jyutping + tone annotations (`v1.1.4`, with homograph and `pinjam` support); 10-second reverse lookup tooltip. |
| **RelaxHK Cantonese** | `鬆` | Keith Li's personal Yale-derived Cantonese `.cin` table (`DataTables/Relaxhk.cin`, `11,671` entries) bundled verbatim with relaxed lazy-sound tolerance, live candidates, Space paging, and MRU ordering. |
| **NewYale Cantonese** | `耶` | Bundled multi-habit Hong Kong Cantonese single-character `.cin` (`DataTables/NewYale.cin` from [`keithligh/NewYale`](https://github.com/keithligh/NewYale), `179,651` entries) preserving exact-key homophone buckets up to `4,096`. |
| **Quick 3** | `速` | Classic KeyKey Quick 3 (`BIG5-HKSCS` default filter), curated-base NFC deduplication, zero PUA tofu glyphs, and independent 3rd-gen preferences. |
| **Cangjie 3** | `倉` | Classic KeyKey Cangjie 3 (`BIG5-HKSCS` default filter) matching traditional leading-candidate order with zero PUA tofu glyphs. |
| **Quick 5 (HK)** | `速` | Authentic Hong Kong 5th-gen Quick with recent-frequency ranking, classic `z*` punctuation priority, HK standard glyphs, and HKSCS coverage. |
| **Cangjie 5 (HK)** | `倉` | Hong Kong Cangjie 5 preserving HK glyph shapes (`裏`, `着`, `羣`, `啓`, `邨`, `滙`, `恒`, `麪`) and paired `<head>*<tail>` wildcards. |
| **Blended Mixed (`BlendedMixed`)** | `混` | Simultaneous CJ3 + HK CJ5 dual-code Cangjie (configurable priority, post-exact 3-to-4-key prefix completions, and dynamic remaining-radical hints like `喿 (+木)`), continuous Cantonese (following your Smart Cantonese scheme), English-to-Cantonese/Traditional translation (`apple → 蘋果`, `but → 但係`, `forget → 唔記得`, `lift → 𨋢`), and seamless URL/email/ASCII tokens (`www.gov.hk`, `gpt4`, `12:30`) with source tags (`倉`, `粵`, `英譯`, `EN`) and raw-English commit on `Enter`. |
| **5-Stroke** | `筆` | Supports standard `hspnz`, HK Cantonese `wsadz`, and macOS / G6 right-hand `jklui` (`o` = `*` wildcard) simultaneously, plus opt-in G6/T5 **`uiojkl`** (`l` = `*`) and **G6 one-handed Numpad mode** (`78945 = 一丨丿丶乛`, `6 = *`, `.` delete/unlock, `0` lock for `1–9`, `+ / -` page) at the top of **Preferences → Generic → 5-Stroke**. |
| **Hanyu Pinyin** | `拼` | Orthodox Traditional Chinese Putonghua Hanyu Pinyin aligned with Hong Kong education standards (full-syllable single characters and 2–4 syllable vocabulary, strict `ü → v`, `'` divider, `kTGHZ2013` Putonghua readings + `kHKGlyph` HK forms, `Tab` tone cycling, opt-in `1–5` numeric tone-drill mode, Reverse Lookup, and User Phrase Editor support). |
| **Smart Phonetic** | `注` | Continuous Traditional Chinese Bopomofo Viterbi engine backed by 2026 McBopomofo + OpenFormosa corpus, with `BopomofoCorrection`. |
| **Traditional Phonetic** | `注` | Classic character-by-character Bopomofo with 5 keyboard layouts and optional Big5 filter. |
| **Custom `.cin` Tables** | `泛` | Import UTF-8, UTF-16, or Big5/CP950 `.cin` tables in **Preferences → Generic** with live auto-compose, HKSCS Plane-2 (`𨋢`), and dynamic frequency ordering. |

### Everyday macOS Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌃Space` or `🌐` (Globe) | Switch macOS input source to **KeyKey** |
| `Shift` *(tap, opt-in)* or `Caps Lock` *(opt-in)* | Toggle Chinese / English mode *(disabled by default so `Shift` never interferes with IDEs such as PyCharm / IntelliJ Double-Shift; enable in Preferences → General)* |
| `Ctrl + \` | Cycle enabled KeyKey input methods |
| `1–9, 0` | Select candidate directly on every keystroke |
| `Space` | Send first / highlighted candidate *(default)* or page to next candidates *(configurable in Preferences → Cantonese; opt-in multi-page Associated Phrases cycling available in Preferences → General or Cangjie / Quick)* |
| `Ctrl + 2..6` or `Shift + ←/→` + `Enter` | Save an inline custom Cantonese phrase on the fly |
| `Tab` | Split syllables manually (`斷詞`) during Cantonese composition |
| `Ctrl + Option + .` | Open the 18-category **Symbol & Snippet Picker** |
| `Ctrl + Option + ,` | Open the 46-key **Screen Punctuation Keypad** |
| `Ctrl + Option + S` *(opt-in)* | Optional shortcut to toggle Traditional / Simplified Chinese (`OpenCC` TC→SC; disabled by default; Floating Bar `[繁]`/`[簡]` always available) |
| `Ctrl + Option + G` *(opt-in)* | Optional shortcut to repeat last committed text *(disabled by default)* |
| `Ctrl + 9` | Open inline **Evaluator** calculator (`=expr`) |
| `` ` `` *(opt-in)* | Optional **One-Key** menu *(disabled by default so backtick never interferes with coding or Markdown)* |

---

## Why KeyKeyMac Stands Apart

| Dimension | Legacy 2009 macOS KeyKey | KeyKeyMac (`v1.2.1`, 2027) |
| :--- | :--- | :--- |
| **Architecture** | 32-bit Intel / obsolete Objective-C++ | **Native Universal Binary (`arm64` Apple Silicon + `x86_64` Intel)** `InputMethodKit` + zero-crate pure-Rust engine |
| **Lexicon Memory** | Per-keystroke SQLite lookups | **`KKLM2026` (`KeyKeyLexicon.klm`, `~45.3 MiB`)** zero-copy POSIX `mmap(PROT_READ, MAP_SHARED)` with FNV-1a verification |
| **User Phrase Sync** | Legacy out-of-process RPC | macOS inbox **`libsqlite3.dylib` in WAL mode** with lock-free `data_version` epoch sync (`~/Library/Application Support/KeyKey`) |
| **Cantonese & HK Suite** | Basic `.cin` lookups or Taiwan-only Mandarin | **Continuous Smart Cantonese Viterbi** (*NewYale* default, *Yale*, *Sidney Lau*, *EduHK*, *Jyutping* last) + **RelaxHK** + **NewYale** + HK **Quick/Cangjie `3代` & `5代`** + **Mixed (Cangjie + Cantonese + EN)** + **5-Stroke G6** + Orthodox **Hanyu Pinyin (`漢語拼音`)** |
| **Cross-Platform Parity** | macOS-only legacy format | **100% `.plist` & SQLite WAL schema compatibility** with [`KeyKeyWin`](https://github.com/keithligh/KeyKeyWin) and [`KeyKeyLinux`](https://github.com/keithligh/KeyKeyLinux) for effortless macOS ↔ Windows ↔ Ubuntu migration |
| **IP & Reproducibility** | Opaque legacy binary blobs | **MIT License**; **27 SHA-256-pinned permissive upstream datasets (11 sources)** + inline WHATWG HKSCS-2016 (`CC0-1.0`) + Keith Li's `Relaxhk.cin` (`MIT`) & `NewYale.cin` (`MIT` / `CC-BY-4.0`) |

---

## Under the Hood: Systems Architecture

<p align="center">
  <img src="docs/assets/architecture-overview.svg" alt="KeyKeyMac Systems Architecture: Reproducible 27-Dataset Lexicon Pipeline and Native macOS InputMethodKit + Pure-Rust Runtime" width="100%" />
</p>

1. **Zero-Crate Pure-Rust Linguistic Core (`EngineRust/`):** Memory-safe pure-Rust static library (`libkeykey_engine.a`, `0` external Cargo crates) compiled Universal (`aarch64-apple-darwin` + `x86_64-apple-darwin`), using `macos_ffi.rs` backed exclusively by macOS inbox `libsqlite3.dylib`, POSIX `mmap`, and `CoreFoundation` (`CFStringNormalize` NFC & CP950/Big5-HKSCS).
2. **Zero-Copy `KeyKeyLexicon.klm` (`"KKLM2026"` v2):** Read-only POSIX `mmap` with FNV-1a integrity verification and sub-millisecond cold start.
3. **Strict Offline `InputMethodKit` Firewall:** `KeyKey.app/Contents/MacOS/KeyKey` links zero networking frameworks (`0` `URLSession`/`CFNetwork` symbols verified at build time). Manual HTTPS update checks with project-signed Ed25519 authenticity + mandatory `CryptoKit.SHA256` verification against `SHA256SUMS.txt` live exclusively in the separate `KeyKeyPreferences.app`.

---

## Privacy and Clean-Room MIT Licensing

- **100% Offline IME Process:** `KeyKey.app` contains zero networking code and opens zero sockets. Your keystrokes and personal phrases never leave your Mac.
- **User-Initiated Update Checks Only:** `KeyKeyPreferences.app` makes zero startup or background network requests; it checks the build-time pinned GitHub release channel strictly when you click **Check for Updates**, verifying the Ed25519 statement (project-signed mode) and `SHA256SUMS.txt`; default `unsigned-unkeyed` builds refuse unverified updates before any network access.
- **Owner-Only Local User Data:** App-managed `~/Library/Application Support/KeyKey` uses `0700` directories and `0600` files (including SQLite `-wal`/`-shm`/`-journal`/`.epoch` sidecars), with a bounded non-destructive startup migration that honestly reports residual ACL/unwritable limitations; the uninstaller preserves data by default and purges only on explicit request (`--purge-user-data`).
- **Permissive 27-Artifact Corpus Firewall (11 Upstream Sources, `Tools/BuildDatabase.py`):** Uses strictly permissive datasets (`MIT`, `CC0-1.0`, `CC-BY-4.0`, `Apache-2.0`, `Unicode-3.0`; zero `GPL`/`LGPL`/`CC-BY-SA`/`ODbL`/`NC`/`BSD-3-Clause`). Full attributions and pinned SHAs ship in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md), inside the `.pkg` License screen, and inside **Preferences → About → View Notices…**.

---

## Building and Testing from Source

### Prerequisites
- macOS 13+ with **Xcode Command Line Tools** (`xcode-select --install`) and **Rust** (`aarch64-apple-darwin` + `x86_64-apple-darwin`).

```bash
# 0. Install Apple Silicon & Intel Rust targets
rustup target add aarch64-apple-darwin x86_64-apple-darwin

# 1. Full Universal build + Rust unit tests (117) + Offline/Path audits + Golden KeyKeyMacTests + .pkg/.dmg packaging
./Tools/build-macos.sh --package

# 2. Optional: also install & register in ~/Library/Input Methods/KeyKey.app for local testing
./Tools/build-macos.sh --install-user --package

# 3. Optional: signed & notarized distribution (for maintainers with Apple Developer ID certificates)
APPLE_DEV_ID_APP="Developer ID Application: Your Name (TEAMID)" \
APPLE_DEV_ID_INSTALLER="Developer ID Installer: Your Name (TEAMID)" \
APPLE_NOTARY_PROFILE="keykey-notary-profile" \
  ./Tools/build-macos.sh --package

# 4. Optional: reproduce KeyKeyLexicon.klm from the 27 pinned upstream corpora (or pass --from-source-only offline)
python3 Tools/BuildDatabase.py --cooker build/universal/KeyKeyDbCooker --repo-root . --output build/data/Databases/KeyKey.db
```

---

## Support KeyKeyMac

<p align="center">
  <a href="https://github.com/keithligh/KeyKeyMac"><img src="docs/assets/badge-star-en.svg" alt="GitHub: Star This Project" height="24" /></a>&nbsp;
  <a href="https://github.com/keithligh/KeyKeyMac/releases"><img src="docs/assets/badge-watch-en.svg" alt="Updates: Watch Releases" height="24" /></a>&nbsp;
  <a href="#our-story"><img src="docs/assets/badge-community-en.svg" alt="Heritage: Keep 我手寫我口 Alive" height="24" /></a>
</p>

If KeyKeyMac brings back the crisp typing flow you loved in classic KeyKey, or helps you write natural Cantonese on macOS, please click **Star** at the top-right of this GitHub repository, check out the Windows 11 edition at [`keithligh/KeyKeyWin`](https://github.com/keithligh/KeyKeyWin) and the Ubuntu Linux edition at [`keithligh/KeyKeyLinux`](https://github.com/keithligh/KeyKeyLinux), and explore [`keithligh/NewYale`](https://github.com/keithligh/NewYale) — the multi-habit Hong Kong Cantonese romanization scheme purpose-built for the KeyKey family.

---

## Contributing

Contributions and macOS bug reports are warmly welcome! Please read [`CONTRIBUTING.en.md`](CONTRIBUTING.en.md) (and [`AGENTS.md`](AGENTS.md) if using an AI coding agent) before opening an Issue or Pull Request:

- **`keithligh/KeyKeyWin` is the upstream SSOT for the shared core:** `EngineRust/`, `DataTables/`, and `Tools/BuildDatabase.py` in this repository are synced one-way from [`keithligh/KeyKeyWin`](https://github.com/keithligh/KeyKeyWin). Please submit all shared engine, dictionary, table, and cross-platform feature proposals to `KeyKeyWin`.
- **`KeyKeyMac` focuses on the macOS native frontend:** Open Issues and PRs here only for macOS-native layers (`MacOS/`, `InputMethodKit`, menu bar, macOS Preferences, and `.pkg` or `.dmg` packaging).

---

## Author

KeyKeyMac created by **Keith Li**, follow me on [LinkedIn](https://www.linkedin.com/in/keithlihk/) or [keithli.com](https://keithli.com).

KeyKeyMac is shared openly under the MIT License in the hope that it serves users and fellow developers for the next 20+ years. You are warmly welcome to study, build upon, or fork this project. If you do, retaining the creator credit above alongside the MIT notice in [`LICENSE.txt`](LICENSE.txt) is very much appreciated.

---

## License

**MIT License** (see [`LICENSE.txt`](LICENSE.txt)). All KeyKeyMac source code is MIT-licensed, and all cooked lexicon inputs use strictly permissive datasets (`MIT`, `CC0-1.0`, `CC-BY-4.0`, `Apache-2.0`, `Unicode-3.0`; zero `BSD-3-Clause`); see [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) for complete upstream attributions and SHA-256 commit pins.

<sub>KeyKeyMac is an independent clean-room community open-source project and is not affiliated with, endorsed by, or sponsored by the Education Bureau (EDB) of the Hong Kong SAR Government or Yahoo.</sub>
