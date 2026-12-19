# KeyKeyMac System Knowledge — Archive

## [RETIRED] 1. Carbon HIToolbox `includeAllInstalled: true` False-Positive `IsEnabled` on `tsInputModeDefaultStateKey`

- **Retired:** 2026-12-19 (`OpenVanillaWithoutModesRevert`; local-only governance trail `docs/governance/Project_State_Audit.md` and `docs/governance/Reasoning_Artifact_OpenVanillaWithoutModesRevert.md`, gitignored).
- **Retraction Reason:** Empirically disproved on live macOS 27 (`HIToolbox` + `IntlPreferences` + `KeyboardSettings.appex`). `TISCreateInputSourceList(nil, false)` STILL reports `IsEnabled == true` for un-enabled modes carrying `tsInputModeDefaultStateKey = true`, and calling `TISEnableInputSource` on a child `kTISTypeKeyboardInputMode` causes `_CreateUnflattenedInputSource` inside a fresh `KeyboardSettings.appex` process to return `nil` (triggering an empty phantom third-party prompt). Single-source modular IMEs (matching `OpenVanilla 1.8.7`) must NOT use `ComponentInputModeDict`; see replacement §1 in `docs/SYSTEM_KNOWLEDGE.md`.
- **Original Text (Archived for Audit Trail):**
  - On macOS 12–27, when an `InputMethodKit` bundle declares `<key>tsInputModeDefaultStateKey</key><true/>` inside `ComponentInputModeDict`, calling `TISGetInputSourceProperty(mode, kTISPropertyInputSourceIsEnabled)` on a `TISInputSource` obtained from `TISCreateInputSourceList(..., includeAllInstalled: true)` returns `true` even before the user has enabled that input mode. Only `TISCreateInputSourceList(..., includeAllInstalled: false)` reflects whether `com.keithli.inputmethod.KeyKey.Main` is genuinely enabled in the user's active Input Menu.

## [RETIRED] 3. Prior `/Library/Input Methods/KeyKey.app` (`kLocalDomain`) Assumption in `IntlDataCache.le*` Flush

- **Retired:** 2026-12-19 (`UserDomainInputMethodsInstall`; local-only governance trail `docs/governance/Reasoning_Artifact_UserDomainInputMethodsInstall.md`, gitignored).
- **Retraction Reason:** Live macOS 27 (`26A428`) forensic inspection proved `CarbonCore!IntlFileCache` (`CCFCheckSearchDirectoryForUserSpecific`: `(domain & 0xfffe) == 0x8004`) treats `kLocalDomain` `/Library/Input Methods` (`0x8003`) as `userSpecific = false`, so wiping `com.apple.IntlDataCache.le*` while `KeyKey.app` lived only in `/Library/Input Methods` caused `TISFileInterrogator` to write an empty cache with zero `KeyKey` entries. Replaced by updated §3 in `docs/SYSTEM_KNOWLEDGE.md` targeting `kUserDomain` `~/Library/Input Methods/KeyKey.app` (matching `OpenVanilla 1.8.7` and `McBopomofo`).
