<div align="center">
  <img src="docs/assets/keykey-logo.png" alt="KeyKey for macOS 標誌" width="108" height="108" />
  <h1>KeyKey for macOS</h1>
  <p>
    <strong>經典 KeyKey 打字靈魂，為 macOS 原生重鑄。</strong><br />
    以<strong>粵語輸入優先</strong>的全套<strong>繁體中文輸入法</strong>：內建連續整句<strong>智慧粵語</strong>，同時齊備<strong>速成／倉頡（5代與3代）</strong>、<strong>五筆畫</strong>、<strong>好打／傳統注音</strong>、一鍵匯入 <strong><code>.cin</code> 自訂碼表</strong>，以及零外部依賴、完全離線的<strong>純 Rust 引擎</strong>。<br />
    <sub>The classic KeyKey typing soul, reborn natively for macOS. Cantonese-first, full Traditional Chinese IME suite.</sub>
  </p>

  <table>
    <tr>
      <td align="center">
        🖥️ <strong>同時提供 Windows 11 原生正式版！</strong> 需要 Windows 版本？立即前往 <strong><a href="https://github.com/keithligh/KeyKeyWin">KeyKey for Windows 11 (<code>KeyKeyWin</code>) →</a></strong><br />
        <sub>Windows 11 與 macOS 共用同一套純 Rust 核心、10 種輸入法、<code>.plist</code> 設定與個人詞庫 &nbsp;·&nbsp; 預設配搭 <a href="https://github.com/keithligh/NewYale"><strong>新耶魯 (NewYale)</strong></a> 粵語方案</sub>
      </td>
    </tr>
  </table>

  <p>
    <sub>KeyKeyMac 由 <strong>Keith Li</strong> 創作，歡迎於 <a href="https://www.linkedin.com/in/keithlihk/">LinkedIn</a> 或 <a href="https://keithli.com">keithli.com</a> 追蹤我</sub>
  </p>

  <p>
    <strong>繁體中文</strong> &nbsp;|&nbsp; <a href="README.en.md"><strong>English</strong></a>
  </p>

  <p>
    <a href="https://github.com/keithligh/KeyKeyMac/releases/latest"><img src="docs/assets/badge-release.svg" alt="最新版本 v1.0.32" height="24" /></a>
    <a href="https://github.com/keithligh/KeyKeyMac"><img src="docs/assets/badge-star-zh.svg" alt="GitHub: 按 Star 支持專案" height="24" /></a>
    <a href="#下載及安裝"><img src="docs/assets/badge-platform.svg" alt="macOS 13+: Apple Silicon 與 Intel" height="24" /></a>
    <a href="#內建輸入法與常用快捷鍵"><img src="docs/assets/badge-hk.svg" alt="內建輸入法：粵、速、倉、筆、注、.cin" height="24" /></a>
    <a href="#核心系統架構"><img src="docs/assets/badge-rust.svg" alt="純 Rust 核心：零外部套件" height="24" /></a>
    <a href="#私隱保障與開源詞庫授權"><img src="docs/assets/badge-privacy.svg" alt="離線輸入法引擎、零追蹤" height="24" /></a>
    <a href="LICENSE.txt"><img src="docs/assets/badge-license.svg" alt="MIT 開源授權" height="24" /></a>
    <a href="README.en.md"><img src="docs/assets/badge-lang-en.svg" alt="README: English" height="24" /></a>
  </p>

  <p>
    <a href="#下載及安裝"><strong>下載及安裝</strong></a> &nbsp;·&nbsp;
    <a href="#windows-版本與新耶魯生態"><strong>Windows 與新耶魯</strong></a> &nbsp;·&nbsp;
    <a href="#初心與理念">初心與理念</a> &nbsp;·&nbsp;
    <a href="#介面與工具預覽">介面預覽</a> &nbsp;·&nbsp;
    <a href="#內建輸入法與常用快捷鍵">輸入法與快捷鍵</a> &nbsp;·&nbsp;
    <a href="#為何選擇-keykeymac">為何選擇 KeyKeyMac</a> &nbsp;·&nbsp;
    <a href="#核心系統架構">系統架構</a> &nbsp;·&nbsp;
    <a href="#私隱保障與開源詞庫授權">開源授權</a> &nbsp;·&nbsp;
    <a href="#從原始碼編譯與測試">從原始碼編譯</a> &nbsp;·&nbsp;
    <a href="#支持與推廣">支持專案</a> &nbsp;·&nbsp;
    <a href="#作者">作者</a>
  </p>

  <br />
  <img src="docs/assets/hero-showcase.png" alt="KeyKeyMac 原生 AppKit 介面預覽：浮動狀態列、macOS 淺色與經典紫黑 10 鍵候選窗、18 分類符號表及反查提示" width="100%" />
</div>

<br />

## 初心與理念

**KeyKeyMac 源於一份熱愛，是 [`KeyKeyWin`](https://github.com/keithligh/KeyKeyWin) 的原生 macOS（Apple Silicon 與 Intel 通用）姊妹版本。** 過去近二十年，無數用家鍾愛經典 KeyKey，不是因為它花巧，而是因為它恰如其分：反應迅捷、浮動列清爽自然、候選字排序貼心順手、自訂 `.cin` 碼表隨插即用。

同時，我們亦希望透過順手自然的粵語輸入法，**守護並傳承粵語「我手寫我口」的書寫藝術**。能夠隨心所欲地打出日常粵語（如 `唔該晒`、`喺邊度`、`屋企`、`傾偈`），是粵語使用者珍貴的語言文化與生活印記。KeyKeyMac 在齊備全套繁體中文輸入法（速成、倉頡、五筆畫、注音與自訂 `.cin`）的基礎上，堅持以粵語輸入為先，讓粵語用家在 Mac 上同樣可以毫無阻礙地寫出自己的聲音。

**由零開始的淨室（Clean-Room）重構，並非分支（Fork），為未來二十年而建。** KeyKeyMac 共用 `KeyKeyWin` 零外部依賴的純 Rust 語言引擎（`EngineRust/`）與 `"KKLM2026"` 零拷貝共享記憶體詞庫，配搭 macOS 原生 `InputMethodKit`（`IMKServer` / `IMKInputController`）、AppKit 非搶焦點浮動視窗、9 分頁 SwiftUI/AppKit 偏好設定，以及 macOS 系統內建 `libsqlite3.dylib` WAL 個人詞庫。

<p align="center">
  <a href="https://github.com/keithligh/KeyKeyMac"><img src="docs/assets/star-banner-zh.svg" alt="請在 GitHub 右上角點按 Star 支持 KeyKeyMac" width="100%" /></a>
</p>

---

## 熟悉手感，粵語優先的全套繁體中文體驗

- **貼近香港日常口語的智慧粵語、鬆馳耶魯與新耶魯：** 支援連續多字詞整句輸入，內建**新耶魯（NewYale，跨習慣融合預設）**、**耶魯粵語（Yale）**、**劉錫祥（Sidney Lau）**、**教院拼音（EduHK）**及**香港粵拼（LSHK Jyutping，永遠排於最後）**，並原封隨附作者 Keith Li 個人持續修訂的**鬆馳耶魯（RelaxHK）** `.cin`（`11,671` 筆）與跨習慣單字碼表**新耶魯（NewYale）**（源自 [`keithligh/NewYale`](https://github.com/keithligh/NewYale)）。
- **齊備所有香港與經典 KeyKey 輸入法：** 隨時切換**速成五代（香港）**、**倉頡五代（香港）**、經典 **速成三代**、**倉頡三代**、**五筆畫**（同時支援 `hspnz`、`wsadz` 及 Apple/HK `jkluio`，另附可選 G6 數字小鍵盤單手模式）、**好打注音**與**傳統注音**，完整保留香港繁體標準字形（`裏`、`着`、`羣`、`啓`、`峯`、`污`、`衞`、`綫`、`邨`、`滙`、`恒`、`麪`、`菓`、`鈎`）及 HKSCS 第二平面字元（如 `𨋢`），零 PUA 豆腐亂碼。
- **一鍵匯入自訂 `.cin` 碼表：** 於 **偏好設定 → 通用** 匯入 UTF-8、UTF-16 或 Big5/CP950 `.cin` 表格（或直接以 `KeyKeyPreferences.app` 開啟 `.cin`），支援即時組字與動態詞頻排序。
- **原生通用 macOS（`arm64` + `x86_64`），100% 離線輸入法引擎：** 支援 *跟隨 macOS 系統主題*、*淺色*、*深色* 與 *經典 KeyKey 紫黑主題*，在 Safari、Chrome、備忘錄、VS Code、JetBrains IDE 與終端機同樣流暢，**打字全程零聯網、零遙測追蹤，並與 Windows 版 `KeyKeyWin` 完全相容 `.plist` 設定與個人詞庫**。

---

## 下載及安裝

> [!TIP]
> **正在使用 Windows 11（或同時使用 Mac 與 Windows）？** 我們亦提供原生 **Windows 11 正式版**：**[前往下載 KeyKey for Windows 11（`keithligh/KeyKeyWin`）→](https://github.com/keithligh/KeyKeyWin)**（支援 `x64` 與 `WOW64 x86`，提供單檔安裝程式及免安裝 `.zip`，設定與個人詞庫與 macOS 完全互通）。

**macOS 13 Ventura 或更新版本（通用版本：Apple Silicon `arm64` 及 Intel `x86_64`）：**

| 安裝檔案 | 說明 |
| :--- | :--- |
| **[`KeyKeyMac-1.0.32.pkg`](https://github.com/keithligh/KeyKeyMac/releases/download/v1.0.32/KeyKeyMac-1.0.32.pkg)** | **推薦：** macOS 原生安裝程式（安裝至 `~/Library/Input Methods/KeyKey.app` 並自動註冊至 macOS 輸入來源） |
| [`KeyKeyMac-1.0.32-Universal.dmg`](https://github.com/keithligh/KeyKeyMac/releases/download/v1.0.32/KeyKeyMac-1.0.32-Universal.dmg) | 通用磁碟映像檔（內附 `KeyKeyMac-1.0.32.pkg`、`Uninstall KeyKeyMac.command` 解除安裝腳本與授權文件） |
| [所有版本（`v1.0.32`）](https://github.com/keithligh/KeyKeyMac/releases/latest) | 版本更新紀錄與 [`SHA256SUMS.txt`](https://github.com/keithligh/KeyKeyMac/releases/download/v1.0.32/SHA256SUMS.txt)（SHA-256 校驗值） |

### 3 步完成 macOS 安裝

1. **下載並執行 `KeyKeyMac-1.0.32.pkg`**（或開啟 `KeyKeyMac-1.0.32-Universal.dmg` 後雙擊 `KeyKeyMac-1.0.32.pkg`）。
   > **macOS Gatekeeper 提示（未經付費 Apple Developer ID 公證之開源版本）：** 若系統顯示「無法驗證開發者」或「Apple 無法檢查是否包含惡意軟體」，只需：
   > - **按右鍵（或按住 Control 點按）** `KeyKeyMac-1.0.32.pkg` → 選擇「**打開**」，或前往「**系統設定 → 隱私權與安全性**」點按「**強制打開**」；或
   > - 於核對 `SHA256SUMS.txt` 後，在終端機移除瀏覽器下載隔離屬性：
   >   ```bash
   >   xattr -dr com.apple.quarantine ~/Downloads/KeyKeyMac-1.0.32*
   >   ```
2. **依安裝精靈完成安裝：** 會將 `KeyKey.app` 安裝至 `~/Library/Input Methods/KeyKey.app`（並自動清理舊版 `/Library/Input Methods/KeyKey.app`）且自動註冊 **KeyKey** 輸入來源。
3. **切換至 KeyKey：** 按 **`⌃Space`**（`Control + Space`）或地球儀鍵（`🌐`）。若選單列未即時顯示 **KeyKey**，請前往「**系統設定 → 鍵盤 → 文字輸入 → 輸入來源 → 編輯… → `+` → 繁體中文 → KeyKey**」手動勾選，或登出再登入一次。

### 更新與乾淨解除安裝

- **應用程式內手動檢查更新：** 點按浮動語言列 `⚙`（或選單列輸入法選單）→ **檢查更新…**，或前往 **偏好設定 → 關於 → 立即檢查更新**。`KeyKeyPreferences.app` 僅於您主動點按時透過 HTTPS 查詢 GitHub Releases，並於開啟安裝包前嚴格驗證 `SHA256SUMS.txt`；升級完整保留 `~/Library/Application Support/KeyKey`。
- **零殘留解除安裝：** 雙擊 `.dmg` 內的 **`Uninstall KeyKeyMac.command`**（或執行 `"./Packaging/macOS/Uninstall KeyKeyMac.command"`），即可自動停用並移除 `KeyKey.app` 與安裝收據，並預設安全保留 `~/Library/Application Support/KeyKey` 個人詞庫與自訂 `.cin` 表格（可於提示時選擇一併清除或加上 `--purge-user-data`）。

---

## Windows 版本與新耶魯生態

| 姊妹開源專案 | 平台／定位 | 為何與 KeyKeyMac 完美配搭 |
| :--- | :--- | :--- |
| **[`keithligh/KeyKeyWin`](https://github.com/keithligh/KeyKeyWin)** | **Windows 11 原生姊妹版**（`x64` 與 `WOW64 x86` TSF + Direct2D） | 同時使用 Windows 電腦，或想推薦給身邊的 Windows 親友與同事？**[`KeyKeyWin`](https://github.com/keithligh/KeyKeyWin)** 是原生 Windows 11 旗艦姊妹版本，共用同一套零外部依賴純 Rust 核心、`"KKLM2026"` 零拷貝詞庫、10 種內建輸入法、`.plist` 偏好設定與 `SmartMandarinUserData.db` SQLite WAL 個人詞庫，在 Windows 與 macOS 之間無縫延續相同的打字手感與自訂詞彙。 |
| **[`keithligh/NewYale`](https://github.com/keithligh/NewYale)** | **新耶魯（`NewYale`）香港粵語方案及 `.cin` 碼表**（收錄 `27,050` 漢字及 HKSCS） | **[`NewYale`（新耶魯）](https://github.com/keithligh/NewYale)** 是**專為配搭 `KeyKeyWin` 與 `KeyKeyMac` 而淨室研發**的多習慣香港粵語拼音方案，同時驅動連續整句**智慧粵語**（預設方案）及內建 **`NewYale.cin`** 單字碼表的離線動態詞頻學習。無須重新學過一套拼音，亦免打聲調數字 `1–6`，即可自然混用**耶魯拼音**、**香港身份證與街牌英文拼法**（`gwaan`／`kwan`／`guan` 皆可直出 `關`）、**劉錫祥**、**教院**、**廣東**及單步口語**懶音**。 |

---

## 介面與工具預覽

以下所有截圖均直接擷取自 KeyKeyMac 正式版原生 **AppKit / CoreText** 輸入法浮動介面與 **SwiftUI** `KeyKeyPreferences.app` 偏好設定程式（Retina 高解析度）。

### 原生螢幕輔助工具與 macOS 選單列狀態圖示

<p align="center">
  <img src="docs/assets/imk-tools-showcase.png" alt="KeyKeyMac 46 鍵螢幕標點符號鍵盤、深色模式符號表、橫式經典候選窗與 macOS 深淺色 Retina 選單列狀態圖示" width="100%" />
</p>

<p align="center">
  <sub><strong>上排：</strong>46 鍵 QWERTY 螢幕標點符號鍵盤（<code>Ctrl + Option + ,</code>）與深色模式 18 分類符號表（<code>Ctrl + Option + .</code>） · <strong>中排：</strong>橫式經典候選字列 · <strong>下排：</strong>清晰銳利的 macOS 深淺色 Retina 選單列範本圖示與輸入模式徽章（<code>粵 鬆 耶 速 倉 筆 注 A 全 簡</code>）。</sub>
</p>

### 偏好設定與個人化調整（`KeyKeyPreferences.app`）

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/prefs-cantonese.png" alt="KeyKeyPreferences 智慧粵語設定分頁" width="100%" /><br />
      <sub><strong>智慧粵語（<code>粵語</code>）：</strong>切換新耶魯（預設）／耶魯／劉錫祥／教院／粵拼、香港懶音容錯、聲母簡拼與空白鍵功能設定。</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/prefs-cangjie.png" alt="KeyKeyPreferences 倉頡與速成五代及三代設定分頁" width="100%" /><br />
      <sub><strong>倉頡與速成（<code>5代 / 3代</code>）：</strong>獨立管理香港五代與經典三代設定、萬用字元（<code>*</code> / <code>?</code>）、標點寬度及非 Big5 香港增補字集輸出。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/prefs-generic-cin.png" alt="KeyKeyPreferences 通用形碼與自訂 .cin 碼表管理分頁" width="100%" /><br />
      <sub><strong>通用與自訂 <code>.cin</code> 管理（<code>通用</code>）：</strong>統一管理鬆馳耶魯、新耶魯與內建香港形碼模組，支援一鍵匯入自訂 <code>.cin</code> 表格與動態字頻排序。</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/prefs-appearance.png" alt="KeyKeyPreferences 外觀主題與即時候選字預覽分頁" width="100%" /><br />
      <sub><strong>外觀與即時預覽（<code>外觀</code>）：</strong>自由切換 macOS 系統主題、淺／深色與經典 KeyKey 紫黑配色、直／橫式候選窗、自訂色彩與即時打字測試區。</sub>
    </td>
  </tr>
</table>

---

## 內建輸入法與常用快捷鍵

### 10 種內建輸入法 + 無限擴充自訂 `.cin` 碼表

| 輸入法 | 徽章 | 特色與核心能力 |
| :--- | :---: | :--- |
| **智慧粵語（`SmartCantonese`）** | `粵` | 連續多音節 Viterbi 引擎，支援**新耶魯（預設）**、**耶魯**、**劉錫祥**、**教院**及**香港粵拼（永遠排最後）**；預設新耶魯內建單步口語懶音容錯、每鍵即時 `1–9, 0` 選字、漸進選詞與 10 秒反查提示。 |
| **鬆馳耶魯（`RelaxHK`）** | `鬆` | 作者 Keith Li 基於耶魯個人修訂的 `.cin` 碼表（`DataTables/Relaxhk.cin`，`11,671` 筆，原封隨附），支援寬鬆懶音拼法與常用字置頂（MRU）。 |
| **新耶魯（`NewYale`）** | `耶` | 隨附跨習慣香港粵語單字 `.cin`（`DataTables/NewYale.cin`，源自 [`keithligh/NewYale`](https://github.com/keithligh/NewYale)，`179,651` 筆），保留高達 `4,096` 筆精確同音字候選。 |
| **速成五代（香港）** | `速` | 正宗香港五代速成，支援動態常用字置頂、香港標準字形與 HKSCS。 |
| **倉頡五代（香港）** | `倉` | 香港倉頡五代，保留香港字形寫法（`裏`、`着`、`羣`、`啓`、`邨`、`滙`、`恒`、`麪`）與 `<首碼>*<尾碼>` 萬用字元。 |
| **速成三代／倉頡三代** | `速`／`倉` | 經典 KeyKey 三代速成與倉頡，經 NFC 去重與零 PUA 豆腐字處理，具獨立三代偏好設定。 |
| **五筆畫** | `筆` | 同時支援標準 `hspnz`、香港粵語 `wsadz` 及 macOS／六碼 `jklui`（`o` 為 `*` 萬用字元），並可於 **偏好設定 → 通用 → 五筆畫** 啟用 **G6 數字小鍵盤單手模式**（`78945 = 一丨丿丶乛`、`6 = *`、`.` 刪筆／返回、`0` 鎖定 `1–9` 選字、`+ / -` 翻頁）。 |
| **好打注音／傳統注音** | `注` | 採用 2026 McBopomofo + OpenFormosa 語料，支援 5 種鍵盤排列、`BopomofoCorrection` 簡拼糾錯與可選 Big5 篩選。 |
| **自訂 `.cin` 碼表** | `泛` | 支援匯入 UTF-8、UTF-16 與 Big5/CP950 `.cin` 表格、HKSCS 第二平面字元（`𨋢`）及動態詞頻學習。 |

### macOS 日常快捷鍵

| 快捷鍵 | 功能說明 |
| :--- | :--- |
| `⌃Space` 或 `🌐`（地球儀鍵） | 切換 macOS 輸入來源至 **KeyKey** |
| `Shift` *（單擊，選用）* 或 `Caps Lock` *（選用）* | 切換中文／英文模式 *（預設停用，絕不干擾 PyCharm／IntelliJ 雙擊 `Shift` 等 IDE 快捷鍵；可於「偏好設定 → 一般」啟用）* |
| `Ctrl + \` | 循環切換已啟用的 KeyKey 輸入法模組 |
| `1–9, 0` | 每鍵即時 10 鍵選取候選字詞 |
| `Space` | 送出首選／反白候選字 *（預設）* 或翻頁 *（可於「偏好設定 → 粵語」自訂）* |
| `Ctrl + 2..6` 或 `Shift + ←/→` + `Enter` | 打字途中即時儲存個人粵語詞彙 |
| `Tab` | 粵語組字時手動斷詞分節 |
| `Ctrl + Option + .` | 開啟 18 分類 **符號與常用文字選擇器** |
| `Ctrl + Option + ,` | 開啟 46 鍵 **螢幕標點符號鍵盤** |
| `Ctrl + Option + S` *（選用）* | 選用快捷鍵：切換繁體／簡體中文（`OpenCC` 繁轉簡；預設停用，浮動列 `[繁]`／`[簡]` 隨時可按） |
| `Ctrl + Option + G` *（選用）* | 選用快捷鍵：重複輸出上一次送出文字 *（預設停用）* |
| `Ctrl + 9` | 開啟即時 **數學運算器（Evaluator）** |
| `` ` `` *（選用）* | 選用 **一點通（One-Key）** 選單 *（預設停用，不干擾寫程式或 Markdown）* |

---

## 為何選擇 KeyKeyMac

| 比較項目 | 2009 舊版 macOS KeyKey | KeyKeyMac（`v1.0.32`，2026） |
| :--- | :--- | :--- |
| **系統架構** | 舊式 32 位元 Intel / Objective-C++ | **原生通用執行檔（Apple Silicon `arm64` + Intel `x86_64`）** `InputMethodKit` + 零套件純 Rust 核心 |
| **詞庫記憶體** | 每鍵查詢 SQLite | **`KKLM2026`（`KeyKeyLexicon.klm`，`35.98 MB`）** 零拷貝 POSIX `mmap(PROT_READ, MAP_SHARED)` 與 FNV-1a 校驗 |
| **個人詞庫同步** | 舊式跨程序 RPC | macOS 系統內建 **`libsqlite3.dylib`（WAL 模式）** 跨進程 `data_version` 即時同步 |
| **粵語與香港支援** | 簡單查表或偏重注音 | **連續智慧粵語 Viterbi**（新耶魯預設／耶魯／劉錫祥／教院／粵拼排最後）+ **鬆馳耶魯** + **新耶魯** + 香港 **速成／倉頡 `5代` 與 `3代`** + **五筆畫 G6** |
| **跨平台相容** | 舊格式互不相通 | 與 [`KeyKeyWin`](https://github.com/keithligh/KeyKeyWin) **100% 相容 `.plist` 與 SQLite WAL 個人詞庫**，Windows ↔ macOS 無縫遷移 |
| **授權與語料** | 舊式二進位資料庫 | **MIT 開源授權**；**19 個經 SHA-256 校驗的寬鬆純文字資料集** + `Relaxhk.cin`（`MIT`）與 `NewYale.cin`（`MIT`／`CC-BY-4.0`） |

---

## 核心系統架構

<p align="center">
  <img src="docs/assets/architecture-overview.svg" alt="KeyKeyMac 系統架構圖：19 個寬鬆授權語料建置流程與原生 macOS InputMethodKit + Rust 執行架構" width="100%" />
</p>

1. **零外部套件純 Rust 核心（`EngineRust/`）：** 編譯為通用靜態函式庫（`libkeykey_engine.a`，零外部 Cargo crate），透過 `macos_ffi.rs` 直接銜接 macOS 內建 `libsqlite3.dylib`、POSIX `mmap` 與 `CoreFoundation`（`CFStringNormalize` NFC 與 CP950/Big5-HKSCS）。
2. **零拷貝 `KeyKeyLexicon.klm`（`"KKLM2026"` v2）：** 唯讀 POSIX `mmap` 映射與 FNV-1a 完整性校驗，實現低於 1 毫秒冷啟動。
3. **嚴格離線 `InputMethodKit` 防火牆：** `KeyKey.app/Contents/MacOS/KeyKey` 零網路函式庫符號（編譯期 `nm -u` 強制核驗）；手動更新檢查與強制 `SHA256SUMS.txt` 校驗僅於獨立的 `KeyKeyPreferences.app` 內按需執行。

---

## 私隱保障與開源詞庫授權

- **輸入法引擎 100% 完全離線：** `KeyKey.app` 不含任何網路程式碼，亦不開啟任何網路連線；您的打字內容與個人詞庫絕不離開本機。
- **僅於主動點按時檢查更新：** `KeyKeyPreferences.app` 啟動及背景零聯網，僅在您點按「立即檢查更新」時透過 HTTPS 連線至 GitHub Releases 並嚴格核對 `SHA256SUMS.txt`。
- **19 個寬鬆授權語料防火牆（`Tools/BuildDatabase.py`）：** 僅採用 `MIT`、`CC0-1.0`、`CC-BY-4.0` 與 `Apache-2.0` 純文字資料集（嚴格排除 `GPL`/`LGPL`/`CC-BY-SA`/`ODbL`/`NC`/`BSD-3-Clause`）。完整授權與校驗紀錄見 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)、`.pkg` 授權頁面及 **偏好設定 → 關於 → 檢視授權與鳴謝…**。

---

## 從原始碼編譯與測試

需求：macOS 13+、**Xcode Command Line Tools**（`xcode-select --install`）與 **Rust**（`aarch64-apple-darwin` + `x86_64-apple-darwin`）。

```bash
# 0. 安裝 Apple Silicon 與 Intel Rust 目標
rustup target add aarch64-apple-darwin x86_64-apple-darwin

# 1. 完整通用編譯 + Rust 單元測試 (74) + 離線與路徑稽核 + KeyKeyMacTests + .pkg/.dmg 打包
./Tools/build-macos.sh --package

# 2. 選用：同時安裝並註冊至 ~/Library/Input Methods/KeyKey.app 供本機測試
./Tools/build-macos.sh --install-user --package

# 3. 選用：使用 Apple Developer ID 簽署與公證正式發佈包
APPLE_DEV_ID_APP="Developer ID Application: Your Name (TEAMID)" \
APPLE_DEV_ID_INSTALLER="Developer ID Installer: Your Name (TEAMID)" \
APPLE_NOTARY_PROFILE="keykey-notary-profile" \
  ./Tools/build-macos.sh --package
```

---

## 支持與推廣

<p align="center">
  <a href="https://github.com/keithligh/KeyKeyMac"><img src="docs/assets/badge-star-zh.svg" alt="GitHub: 按 Star 支持專案" height="24" /></a>&nbsp;
  <a href="https://github.com/keithligh/KeyKeyMac/releases"><img src="docs/assets/badge-watch-zh.svg" alt="版本通知: Watch 新版本" height="24" /></a>&nbsp;
  <a href="#初心與理念"><img src="docs/assets/badge-community-zh.svg" alt="文化傳承: 守護粵語 我手寫我口" height="24" /></a>
</p>

如果 KeyKeyMac 讓你重拾經典 KeyKey 爽快順手的打字節奏，或幫助你在 macOS 更自在地書寫香港粵語，歡迎在 GitHub 右上角點按 **Star** 支持這個開源專案，亦歡迎瀏覽 Windows 11 版本 [`keithligh/KeyKeyWin`](https://github.com/keithligh/KeyKeyWin)，以及專為 `KeyKeyWin` 與 `KeyKeyMac` 研發的多習慣香港粵語方案 [`keithligh/NewYale`](https://github.com/keithligh/NewYale)。

---

## 作者

KeyKeyMac 由 **Keith Li** 創作，歡迎於 [LinkedIn](https://www.linkedin.com/in/keithlihk/) 或 [keithli.com](https://keithli.com) 追蹤我。  
<sub>KeyKeyMac created by Keith Li, follow me on <a href="https://www.linkedin.com/in/keithlihk/">LinkedIn</a> or <a href="https://keithli.com">keithli.com</a>.</sub>

KeyKeyMac 以 MIT 開源授權釋出，衷心期望它能陪伴用家與開發者走過未來二十年甚至更長的日子。誠摯歡迎各位研究、改編或 Fork 本專案；若您以此建立衍生作品，除了依 MIT 條款保留 [`LICENSE.txt`](LICENSE.txt) 外，如能一併保留上述原作者署名，將非常感激。

---

## 授權條款

本專案採用 **MIT 授權條款（MIT License）**（詳見 [`LICENSE.txt`](LICENSE.txt)）。所有 KeyKeyMac 原始碼均以 MIT 授權釋出，所有編譯詞庫均嚴格採用相容的寬鬆授權純文字資料集（`MIT`、`CC0-1.0`、`CC-BY-4.0`、`Apache-2.0`；零 `BSD-3-Clause`）；完整上游出處與 SHA-256 校驗紀錄請參閱 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

<sub>KeyKeyMac 為獨立開發的開源專案，與 Yahoo 並無任何隸屬、認可或贊助關係。</sub>
