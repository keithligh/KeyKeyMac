# KeyKeyMac System Knowledge — Platform Hidden Truths

## 1. Single-Source macOS `InputMethodKit` Bundles Must Use `kTISTypeKeyboardInputMethodWithoutModes` and Respect `com.apple.inputsources` `cfprefsd` Policy

- **Hidden Truth:** On macOS 12–27, declaring `ComponentInputModeDict` turns the primary TIS source (`com.keithli.inputmethod.KeyKey`) into `kTISTypeKeyboardInputMethodModeEnabled` (`IsSelectCapable = false`). Live macOS 27 (`26A428`) inspection proved: (1) `TISCreateInputSourceList(nil, false)` reports `IsEnabled == true` for un-enabled modes with `tsInputModeDefaultStateKey = true`; (2) third-party IMEs live in `com.apple.inputsources` (`AppleEnabledThirdPartyInputSources`) under `cfprefsd` `platform-policy: true` (denying third-party `TISDisableInputSource` writes); and (3) enabling a child `kTISTypeKeyboardInputMode` fails `_CreateUnflattenedInputSource` (`nil`) in `KeyboardSettings.appex`, popping a phantom prompt. Omitting `ComponentInputModeDict` (matching `OpenVanilla 1.8.7`) registers a single selectable `kTISTypeKeyboardInputMethodWithoutModes` source pairing cleanly with `LSUIElement = true`, a non-activating Floating Status Bar, and 2-rep HiDPI `KeyKeyMenuTemplate.tiff`.
- **Consequence if Violated:** KeyKey disappears from both System Settings → Input Sources (`Edit…` and `+` Add) and `Control + Space`, installer enablement shows an empty phantom prompt, checking only `com.apple.HIToolbox` reports KeyKey disabled even after approval, and `TISDisableInputSource` emits `sandboxd` policy violations.
- **Rule:** Never add `ComponentInputModeDict` to single-source `MacOS/IME/Info.plist`. Keep `kTISTypeKeyboardInputMethodWithoutModes` + `LSUIElement = true` + 2-rep HiDPI `KeyKeyMenuTemplate.tiff`, check both `com.apple.inputsources` (`AppleEnabledThirdPartyInputSources`) and `com.apple.HIToolbox` (`AppleEnabledInputSources`), and never invoke `TISDisableInputSource` during `registerAndRequestEnable`.
- **Reader:** `MacOS/Tests/KeyKeyMacTests.swift` (Section 12 `WithoutModes` `Info.plist`, 4-locale `InfoPlist.strings`, and 2-rep HiDPI `KeyKeyMenuTemplate.tiff` checks) & `MacOS/IME/AppDelegate.swift` (`KeyKeyTISInputSources`).

## 2. Never SIGTERM ExtensionKit `KeyboardSettings` or `TextInputMenuAgent` from Installer `postinstall`

- **Hidden Truth:** On macOS 13–27, `KeyboardSettings.appex` is an ExtensionKit XPC view service hosted inside `System Settings.app`. Sending `SIGTERM` (`killall KeyboardSettings`) from `.pkg` `postinstall` while `System Settings → Keyboard` is open triggers `SettingsExtensionHostView` error `Code=15` (`Extension process 'Keyboard(<pid>)' exited.`) and presents a blocking modal alert sheet inside `System Settings.app`. When `KeyKey --register-input-source --select` calls `TISEnableInputSource` immediately afterward, `System Settings` drops both the Apple Event and the deep-link URL (`Ignoring URL because a sheet is presented.`), silently preventing enablement while `TextInputMenuAgent` is mid-respawn.
- **Consequence if Violated:** Users installing `.pkg` while viewing **System Settings → Keyboard** see a crash dialog (`Extension process 'Keyboard' exited.`), the KeyKey enable confirmation sheet is discarded, and KeyKey stays absent from the input switcher.
- **Rule:** Never `killall` `KeyboardSettings`, `TextInputMenuAgent`, or `TextInputSwitcher` from `Packaging/macOS/scripts/postinstall`. Refresh bundle metadata non-destructively via `CFBundleVersion` increment, `lsregister -f -R -trusted`, `killall KeyKey`, per-container `IntlDataCache.le*` invalidation, and `KeyKey --register-input-source` followed by post-launch selection (`--select-on-launch` / `--select-running`).
- **Reader:** `MacOS/Tests/KeyKeyMacTests.swift` (Section 12 `postinstall` non-destructive contract test) & `Packaging/macOS/scripts/postinstall`.

## 3. Install `KeyKey.app` into `~/Library/Input Methods` (`kUserDomain`), Heal Stale `AppleInputSourcesInUIOrderPasteboard`, & Flush Per-Container `IntlDataCache.le*`

- **Hidden Truth:** On macOS 27 (`26A428`), `CarbonCore!IntlFileCache` (`(domain & 0xfffe) == 0x8004`) excludes `kLocalDomain` `/Library/Input Methods` while the system cache sits on the read-only SSV; only `kUserDomain` `~/Library/Input Methods` populates per-user and per-container `DARWIN_USER_CACHE_DIR/com.apple.IntlDataCache.le.kbdx`. Also, `HIToolbox` caches selectable sources on named Carbon Pasteboard `"AppleInputSourcesInUIOrderPasteboard"` across `TISRegisterInputSource`, and `lsd` indexes `build/stage/KeyKey.app`.
- **Consequence if Violated:** KeyKey is completely invisible in **System Settings → Keyboard → Input Sources (`+` → Chinese, Traditional)** or absent from the Menu Bar (`TextInputMenuAgent`) and `Control + Space` (`TextInputSwitcher`), or staging bundles shadow `~/Library/Input Methods/KeyKey.app` in LaunchServices.
- **Rule:** Ship `KeyKey.app` as `KeyKey.app.tgz` at `/Library/Application Support/KeyKeyMac` (no `--component-plist`, xattrs stripped), deploy into `$CONSOLE_HOME/Library/Input Methods/KeyKey.app` as the owning user via SSV `/usr/bin/perl` POSIX privilege drop (never `/usr/bin/sudo`; resolve `$CONSOLE_HOME` via `dscl -plist` + `plutil`), migrate other KeyKey-enabled local accounts before removing legacy `/Library/Input Methods/KeyKey.app`, flush guarded `DARWIN_USER_CACHE_DIR/com.apple.IntlDataCache.le*` and `*/com.apple.IntlDataCache.le*`, include 8-byte `Contents/PkgInfo` (`APPLKEYK`), rebuild `"AppleInputSourcesInUIOrderPasteboard"` in-process right after `PasteboardClear` before broadcasting `HIToolbox` notifications, and run `lsregister -u` on `build/stage/KeyKey.app`.
- **Reader:** `MacOS/Tests/KeyKeyMacTests.swift` (Section 12 `PkgInfo`, `postinstall`, and `AppDelegate` `AppleInputSourcesInUIOrderPasteboard` contracts), `MacOS/IME/AppDelegate.swift`, `Packaging/macOS/scripts/postinstall`, and `Tools/build-macos.sh`.

## 4. Set `NSPanel.isFloatingPanel` Before `level = .statusBar` and Select Input Source Only After `IMKServer` Binds

- **Hidden Truth:** Two AppKit / `InputMethodKit` behaviors silently hide the Floating Status Bar right after install if ordered backwards: (1) assigning `p.isFloatingPanel = true` *after* `p.level = .statusBar` (`25`) causes AppKit's `NSPanel.setFloatingPanel(_:)` setter to clobber `p.level` back down to `.floating` (`3`), verified directly via `CGWindowListCopyWindowInfo` (`kCGWindowLayer = 3`); and (2) invoking `TISSelectInputSource` via CLI `--register-input-source --select` *before* `KeyKey.app` launches its `IMKServer` (`KeyKey_1_Connection`) causes macOS `TSM` to fall back to `com.apple.keylayout.ABC`, while `/usr/bin/open -g KeyKey.app --args --select-on-launch` silently drops `--args` if `IMK` auto-respawned `KeyKey.app` milliseconds after `killall KeyKey`.
- **Consequence if Violated:** After install or upgrade, macOS stays on `ABC` (`CURRENT_TIS = com.apple.keylayout.ABC`), the Floating Bar stays offscreen (`0` on-screen `KeyKey` windows), or renders at `kCGWindowLayer = 3` instead of `.statusBar` (`25`).
- **Rule:** Always set `p.isFloatingPanel = true` *before* `p.level = .statusBar` in `MacOS/IME/FloatingBarPanel.swift`, separate `--register-input-source` from post-launch selection (`open -g "$USER_APP" --args --select-on-launch` + `sleep 0.5` + `--select-running` posting `com.keithli.KeyKey.SelectInputSource` after `IMKServer` binds), and re-check `isKeyKeySelectedInputSource()` at `+0.15s` in `handleSelectedInputSourceChanged(_:)` so `KeyKey <-> ABC` hide/show transitions stay deterministic.
- **Reader:** `MacOS/Tests/KeyKeyMacTests.swift` (Section 12 `fbCtrl.panelLevel == .statusBar`, `postinstall`, and `AppDelegate` `--select-on-launch` / `--select-running` assertions), `MacOS/IME/FloatingBarPanel.swift`, `MacOS/IME/AppDelegate.swift`, and `MacOS/IME/main.swift`.

## 5. Prevent Frontmost-App `HIToolbox` `kCFBooleanFalse` Poisoning & `fDisabledInputSources` Push via Atomic `RENAME_SWAP`, Unconditional `'isen'` Broadcast, & macOS 13–15 `InputMethodConnectionName` Parity

- **Hidden Truth:** ARM64 disassembly of macOS 27 (`26A428`) `HIToolbox` and `InputMethodKit` proved: (1) on every `SETFRONT`, `MyActivateTSMDocument` inside the frontmost app sends `kTSMMessageRestrictDisabledInputSources` if its `x25` omits `KeyKey`, reverting `CURRENT_TIS` to `ABC` and filling `fDisabledInputSources`; (2) `'isin'` (`AppleInstalledInputSourcesChangedNotification`) never sets `sEnabledInputSourcesInvalidated` — only `'isen'` (`AppleEnabledInputSourcesChangedNotification`) invalidates `sKeyboardInputSourcesArray`; (3) deleting `~/Library/Input Methods/KeyKey.app` transiently (`InputSourceCacheIndex == -1`) causes running apps to memoize `IsSelectCapable = kCFBooleanFalse` until restart; and (4) `LSMinimumSystemVersion = 13.0` still requires `InputMethodConnectionName` in `Info.plist` for macOS 13–15 legacy `IMKServer`.
- **Consequence if Violated:** Non-atomic `rm -rf` + `tar`/`cp` or skipping `'isen'` leaves running apps blocking switching once `System Settings` is backgrounded; stripping `InputMethodConnectionName` breaks macOS 13–15 clients.
- **Rule:** Stage `KeyKey.app` in same-volume `~/Library/Caches` and deploy atomically via Darwin `RENAME_SWAP` (SSV `/usr/bin/perl` `SYS_renameatx_np` `488` in `postinstall`, `KeyKey --deploy-bundle` in `--install-user`, clearing user `UF_IMMUTABLE` with backup-swap rollback); rebuild session pasteboards only after `_TSMCopySelectableInputSourcesInUIOrder` resolves (`defer { dlclose(handle) }`) and broadcast `'isin'` + `'isen'` + `kTISNotifyEnabledKeyboardInputSourcesChanged` whenever `forceInstalledNotify && enabledInPrefs`; flush per-container `*/com.apple.IntlDataCache.le*` in `Uninstall KeyKeyMac.command`; and keep `InputMethodConnectionName = KeyKey_1_Connection`.
- **Reader:** `MacOS/Shared/PlistStore.swift` (`KeyKeyBundleDeployer`), `MacOS/IME/main.swift` (`--deploy-bundle`), `MacOS/IME/AppDelegate.swift` (`KeyKeyTISInputSources`), `Packaging/macOS/scripts/postinstall`, `Tools/build-macos.sh`, `Packaging/macOS/Uninstall KeyKeyMac.command`, and `MacOS/Tests/KeyKeyMacTests.swift` (Section 12).

## 6. Gate `IMKInputController.applySnapshot` on Step Effects and Clear Non-Composing `CandidateState::Associated` Across 1-Stage macOS Exits

- **Hidden Truth:** Unlike Windows TSF's 2-stage `OnTestKeyDown` -> `OnKeyDown` pipeline (which guards `applyStepResult` on `handled || stateChanged || !committedText.empty() || ...` and runs `kk_session_dismiss_associated_if_any` on unhandled probes), macOS `IMKInputController.handle(_:client:)` runs 1-stage (`testOnly = false`) and receives standalone `.flagsChanged` events for every bare modifier press (`Shift`, `Control`, `Option`, `Command`, `CapsLock`). Calling `applySnapshot` unconditionally on a no-op `KeyKeyStepSnapshot()` (`handled == false && stateChanged == false`, default `candidateVisible == false`) immediately hides `candidatePanel` (e.g. `AssociatedPhrase` `聯想字表` disappears the instant `Shift` is pressed for `Shift+1..9`, regardless of `IgnoreShiftAsAlphanumericModeToggleKey`) and wipes active `markedText` / `floatingInputBuffer`, while `EngineRust` retains `CandidateState::Associated`. Conversely, once `applySnapshot` is properly gated, every 1-stage `.keyDown` pass-through exit (`cmdDown`, disabled `Ctrl+\`, `translateToOVKey == nil`), mode/IM switch (`toggleAlphanumericModeWithToast`, `cycleInputMethodWithToast`, `selectInputMethodWithToast`, `toggleFullWidthModeWithToast`), client lifecycle call (`commitComposition`, `deactivateServer`), and external host-app click (`NSEvent.addGlobalMonitorForEvents`, which never fires for `KeyKey.app`'s own panels) must explicitly clear non-composing `CandidateState::Associated` (`isComposing == false && isCandidateVisible == true`).
- **Consequence if Violated:** Pressing `Shift` hides `聯想字表` while `Shift+1..9` still commits phrases blind; bare modifier presses flicker/clear inline composition; tapping bare `Shift` to switch to English leaves a zombie `CandidateState::Associated` that hijacks the next English keystroke; or `⌘C`/`F1`/host-app clicks leave `聯想字表` stranded on screen.
- **Rule:** Gate `KeyKeyInputController.handle(_:client:)` on `snap.hasEngineOrUIEffects` (`KeyKeyWireDecoder.swift`), clear `isComposing || isCandidateVisible` on mode/IM switches and non-composing `CandidateState::Associated` on all 1-stage `.keyDown` pass-through exits and host-app dismissal hooks (`KeyKeyEngineWrapper.swift`, `KeyKeyInputController.swift`), and compile `KeyKeyInputController.swift` + `CandidatePanel.swift` into `KeyKeyMacTests` to test full `NSEvent` `.flagsChanged` + `.keyDown` sequences end-to-end.
- **Reader:** `MacOS/Shared/KeyKeyWireDecoder.swift` (`hasEngineOrUIEffects`), `MacOS/Shared/KeyKeyEngineWrapper.swift` (`dismissAssociatedIfAnyLocked`), `MacOS/IME/KeyKeyInputController.swift`, `Tools/build-macos.sh`, and `MacOS/Tests/KeyKeyMacTests.swift` (Section 13).

## 7. Never Execute Ad-Hoc Staging Binaries, Invoke `/usr/bin/sudo`, or `sed`-Parse `dscl` Home Paths in `.pkg` `postinstall` on macOS 27

- **Hidden Truth:** On macOS 27 (`Installer.app` / `package_script_service`), four `postinstall` traps cause `PKInstallErrorDomain Code=112` (`安裝失敗`): (1) running an ad-hoc staging binary (`$stage/KeyKey.app/.../KeyKey --deploy-bundle`) out of `~/Library/Caches/` triggers `amfid Code=-423` / `syspolicyd Code=-67018`; (2) `/usr/bin/sudo -H -u` inside non-TTY root scripts invokes `/etc/sudoers` + PAM while `/usr/bin/python3` requires CLT; (3) `dscl . -read ... NFSHomeDirectory` wraps spaced paths onto the next line, breaking `sed`; and (4) `UF_IMMUTABLE` bundles or `uid 0` `~/Library/Input Methods` dirs fail `renamex_np`.
- **Consequence if Violated:** Users on macOS 27.2.1+ hit `安裝失敗` at `摘要`.
- **Rule:** In `Packaging/macOS/scripts/postinstall`, use Apple SSV `/usr/bin/perl` (zero CLT, zero `/usr/bin/sudo`) for POSIX UID/GID drop, `O_RDONLY|O_NOFOLLOW|O_DIRECTORY` `uid 0` dir repair, stdin `tar -xzf -`, and `SYS_renameatx_np` (`488`, `RENAME_SWAP`) + rollback swap; resolve homes via `dscl -plist` + `plutil`; test with a poisoned `exit 99` staging binary and spaced/CJK home paths.
- **Reader:** `MacOS/Tests/KeyKeyMacTests.swift` (Section 12), `Packaging/macOS/scripts/postinstall`, and `MacOS/Shared/PlistStore.swift`.

## 8. macOS 27 SwiftUI `ObservableObject` View-Update Deferral, `.buttonStyle(.plain)` Hit Areas, & `KeyKeyWin` `⇧1..⇧9` Selection Badges

- **Hidden Truth:** Three macOS AppKit/SwiftUI traps surfaced on macOS 27: (1) `.buttonStyle(.plain)` excludes `Color.clear` pixels from hit-testing unless `.contentShape(Rectangle())` is attached to the framed label container; (2) AppKit-bridged SwiftUI controls (`NSSegmentedControl`, `NSTableView` `List`, `Toggle`, `NSPopUpButton`, `NSStepper`) execute `Binding.set` inside SwiftUI's active `AttributeGraph` update transaction, so synchronous `@Published` writes emit `1` `[com.apple.runtime-issues:SwiftUI]` Fault per write per mounted `@ObservedObject` subscriber (`24 × 6 = 144` faults per Cangjie generation switch); and (3) `EngineRust` sends `"!@#$%^&*("` for `AssociatedPhrase` expecting the UI layer (`KeyKeyWin/WindowsModern/TSF/CandidateWindow.cpp:21-33`) to format `!`..`(` as `⇧1`..`⇧9` and `' '` as `␣`. Also, CLT `swiftc` lacks `SwiftUIMacros` (`@State` / `@Observable`).
- **Consequence if Violated:** Unselected Preferences tab cells have dead click zones; switching Cangjie generation or toggling settings logs hundreds of SwiftUI UB faults; and Associated Phrases show cryptic `!@#$%^&*(` symbols instead of `⇧1..⇧9`.
- **Rule:** Attach `.contentShape(Rectangle())` to `.buttonStyle(.plain)` tab buttons (`PreferencesMain.swift`); route SwiftUI `Picker`/`Toggle`/`Stepper`/`List`/`ColorPicker` writes through `PreferencesStore.deferredBinding` / `deferViewAction` and `TextField`s through `textFieldBinding` (using a FIFO queue flushed via `flushPendingViewActions()` on `OK`/`Apply`/`saveAll`/`selectTab`, cleared on `loadAll`, with execution-time equality guards and plain `let store` on leaf helpers); and format `!..(` -> `⇧1..⇧9` and `' '` -> `␣` in `KeyKeyCandidatePanelController.formatSelectionKeyLabel`.
- **Reader:** `MacOS/Tests/KeyKeyMacTests.swift` (Sections 13 & 14), `MacOS/Preferences/PreferencesMain.swift`, `MacOS/Preferences/PreferencesStore.swift`, and `MacOS/IME/CandidatePanel.swift`.

## 9. Align `com.keykeywin.KeyKey.plist` Appearance Ranges & Keys Between `EngineRust`, `KeyKeyPreferences`, and `Tools/sync-from-keykeywin.sh`

- **Hidden Truth:** `EngineRust/src/engine.rs` (`refresh_appearance_settings`) is the single canonical parser of `com.keykeywin.KeyKey.plist` for `KeyKey.app`, and `./Tools/sync-from-keykeywin.sh` overwrites `EngineRust/src/*.rs` from upstream `KeyKeyWin` tags. When macOS `KeyKeyPreferences` allowed `CandidateListFontSize` `10...32 pt` while upstream `engine.rs` checked `if (11..=28).contains(&sz)` without clamping, saving `10` or `29..=32 pt` silently reset `KeyKey.app` back to `14 pt`; similarly, writing `"ShouldKeyboardFollowCursor"` instead of `engine.rs`'s `"KeyboardFormShouldFollowCursor"` made the macOS cursor-follow checkbox a no-op.
- **Consequence if Violated:** Selecting `29–32 pt` in `KeyKeyPreferences` previews large text while `KeyKey.app` snaps back to `14 pt`, unchecking cursor-follow is ignored, and future `KeyKeyWin` syncs overwrite local `engine.rs` patches unless guarded in `sync-from-keykeywin.sh`.
- **Rule:** Keep `PreferencesStore.candidateFontSizeRange = 11...32` aligned with `sz.clamp(11, 32)` in `EngineRust/src/engine.rs` (and `CandidatePanel`/`FloatingInputBufferPanel` caps), persist canonical `"KeyboardFormShouldFollowCursor"` (retiring `"ShouldKeyboardFollowCursor"` with read fallback), preserve both `engine.rs` guards idempotently in `Tools/sync-from-keykeywin.sh`, and assert full `11...32 pt` + cursor-follow round-trips in `KeyKeyMacTests` S14.
- **Reader:** `EngineRust/src/engine.rs`, `Tools/sync-from-keykeywin.sh`, `MacOS/Preferences/PreferencesStore.swift`, `MacOS/Preferences/PreferencesTabsExtra.swift`, `MacOS/IME/CandidatePanel.swift`, and `MacOS/Tests/KeyKeyMacTests.swift` (Section 14).

## 10. Apple `libsqlite3.dylib` Requires `PERSIST_WAL = 1` & `0`-Byte `-wal` Immutable Checks

- **Hidden Truth:** Apple's `/usr/lib/libsqlite3.dylib` defaults `PERSIST_WAL = 1` (truncating `-wal` to `0` bytes on sole-writer close instead of unlinking) because macOS `SQLITE_OPEN_READONLY` rejects unlinked WAL DBs (`SQLITE_CANTOPEN 14`). Active WALs always have `wal_len >= 32`.
- **Consequence if Violated:** Setting `PERSIST_WAL = 0` breaks `open_readonly`; checking only `!s.wal_exists` disables `?immutable=1` reads and clears `last_verified_storage` on macOS.
- **Rule:** Keep `PERSIST_WAL = 1` and implement `open_readonly_immutable` in `macos_ffi.rs`, use `DbStorageStamp::is_checkpointed_for_immutable_read` (`(!wal_exists || wal_len == 0) && !journal_exists`) in `EngineRust/src/user_db.rs`, and guard it in `Tools/sync-from-keykeywin.sh`.
- **Reader:** `EngineRust/src/user_db.rs`, `EngineRust/src/macos_ffi.rs`, & `Tools/sync-from-keykeywin.sh`.

## 11. `IMKInputController` System Menu Bar Uses `NSDictionary` & XPC Strips `representedObject`

- **Hidden Truth:** Top-right System Input Menu clicks invoke `IMKInputController.doCommand(by:command:)` with `sender` as `NSDictionary` (`kIMKCommandMenuItemName` / `kIMKCommandClientName`), and macOS 26/27 XPC serialization can strip `NSMenuItem.representedObject` to `nil` while preserving integer `NSMenuItem.tag`.
- **Consequence if Violated:** Typing `@objc` actions as `(_ sender: NSMenuItem)` or relying only on `representedObject` causes System Menu Bar sub-IM and Reverse Lookup clicks to fail silently (`KeyKeyMac#5`).
- **Rule:** Expose all `IMKInputController` `@objc` menu actions as `(_ sender: Any?)`, unpack `(menuItem, client)` from both `NSDictionary` and `NSMenuItem`, assign positive integer `tag`s (`1000+`/`2000+`) alongside `representedObject`, use `ensureSession()`, and test `representedObject == nil` + `tag` in `KeyKeyMacTests` S13r.
- **Reader:** `MacOS/IME/KeyKeyInputController.swift` & `MacOS/Tests/KeyKeyMacTests.swift`.

## 12. Never Pair `.stationary` with `.canJoinAllSpaces` on macOS IME `NSPanel`s — Separate Persistent vs Transient Space Policy and Observe `activeSpaceDidChangeNotification`

- **Hidden Truth:** On macOS 15–27 (`KeyKeyMac#12`, macOS `26.7.5`), pairing `.stationary` (intended for desktop-pinned wallpaper widgets) with `.canJoinAllSpaces` on IME `NSPanel`s across `orderOut(nil)` / `orderFrontRegardless()` transitions can desync WindowServer Space membership (`kCGWindowIsOnscreen == false` on the new Space even when AppKit reports `isVisible == true`), stranding both the Floating Status Bar and Candidate Panel on Desktop 1. Additionally, AppKit forbids setting both `.canJoinAllSpaces` and `.moveToActiveSpace` simultaneously, `FloatingBarPanel` permanently latching `hasPositioned` strands it on Display 1 across multi-display Spaces, and preserving `hasValidCaretRect` across `deactivateServer(_:)` leaks Desktop 1 coordinates to Desktop 2.
- **Consequence if Violated:** Switching macOS Desktops/Spaces leaves the Floating Status Bar stuck on the original Desktop and hides the Candidate Panel on the new Desktop so users cannot select candidates.
- **Rule:** Route all 6 IME panels through `KeyKeyPanelSpacePolicy` (`ToolTipAndToastPanel.swift`): use `[.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]` for persistent `FloatingBarPanel`, `[.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle, .transient]` for all 5 transient/on-demand popups (`CandidatePanel`, `FloatingInputBufferPanel`, `ToolTipAndToastPanel`, `SymbolPanel`, `PunctuationKeyboardPanel`), never set `.stationary` or both Space flags together, observe `NSWorkspace.activeSpaceDidChangeNotification` + `didChangeScreenParametersNotification` in `AppDelegate.swift` to re-attach visible panels onto the active Space (`orderOut(nil)` -> `orderFrontRegardless()`), keep `isFloatingPanel = true` before `level` on all 6 panels, and reset `hasValidCaretRect` / `lastCaretRect` in `KeyKeyInputController.deactivateServer(_:)`.
- **Reader:** `MacOS/Tests/KeyKeyMacTests.swift` (Section 12 & `S13v` 6-panel Space-policy assertions), `MacOS/IME/ToolTipAndToastPanel.swift` (`KeyKeyPanelSpacePolicy`), `MacOS/IME/AppDelegate.swift`, and `MacOS/IME/KeyKeyInputController.swift`.

## 13. macOS Platform Capability Probes & Fallback Matrix

- **Hidden Truth:** Each macOS integration KeyKeyMac depends on can be missing,
  malformed, or change behavior on a future OS release (private HIToolbox
  symbols, TIS property/preference shapes, TIS action statuses, input-source
  lists, Carbon pasteboards, per-user caches, LaunchServices registration,
  menu-badge API availability, `NSWorkspace` results, `NSSound`, panel level
  ordering, and installer/deployer CLI tools). Hard-coding assumptions or
  force-casting system types turns a capability change into a crash or silent
  corruption; probes with typed fallbacks keep typing usable and emit a
  diagnostic instead.
- **Rule:** Route this integration through the shared, injectable guards in
  `MacOS/Shared/KeyKeyPlatformGuards.swift` (Foundation/Darwin/Security only, no
  networking) and keep every probe injectable for tests in
  `MacOS/Tests/KeyKeyM2PlatformGuardTests.swift`. Probe capabilities rather than
  cutting support by a hard OS version number; prefer graceful degradation with
  diagnostics over crashing. Preserve the existing safety rules in Sections 1–12
  (no `ComponentInputModeDict`, no killing ExtensionKit/TextInput agents,
  user-domain atomic install, panel ordering, no staging-binary execution, no
  `/usr/bin/sudo`).

| Integration | Location / Guard | Fallback / Degradation Behavior | Diagnostic | Future-OS Risk / Residual |
|---|---|---|---|---|
| HIToolbox private symbols `_TSMCopySelectableInputSourcesInUIOrder`, `_InvalidateAllEnabledInputSourceState` | `KeyKeyHIToolboxProbe` + `KeyKeySymbolLookup` / `KeyKeySystemSymbolLookup` (`dlopen`/`dlsym`, `defer` `dlclose`) in `MacOS/Shared/KeyKeyPlatformGuards.swift`; used by `AppDelegate` pasteboard rebuild | Missing `dlopen` or either symbol returns `.unavailable`; existing input-source pasteboards are preserved and never cleared or rebuilt; never crashes | `HIToolbox dlopen failed; keeping existing input source pasteboards` / `<symbol> unavailable; keeping existing input source pasteboards` | Private SPI may be renamed, removed, or behave differently in a future HIToolbox; rebuild remains best-effort only |
| TIS property accessors (`TISGetInputSourceProperty` returning CFString/CFBoolean/CFURL) | `KeyKeyTISPropertyAccessor` (`stringResult`/`boolResult`/`urlResult`) checks `CFGetTypeID` against `CFStringGetTypeID`/`CFBooleanGetTypeID`/`CFURLGetTypeID` before bridging | Unexpected/missing raw property returns typed `.malformed`/nil/false fallback with diagnostic; never force-casts an unknown `CFTypeRef` | `TIS <property>: expected CFString/CFBoolean/CFURL, got CFTypeID ...; using nil/false fallback` | A future TIS could return a different CF type or null opaque pointer; callers must tolerate nil/false |
| TIS preference domains `com.apple.inputsources` (`AppleEnabledThirdPartyInputSources`) and `com.apple.HIToolbox` (`AppleEnabledInputSources`) | `KeyKeyTISPreferencesParser.parseEnabledEntries` / `enabledEntryFound`; pure tolerant parser over `Any?` plist shapes | Tolerates nil, wrong top-level shapes, non-dict entries, and malformed values; returns typed `.enabled`/`.disabled`/`.malformed`; malformed is treated as not-enabled safety | Malformed preference shape diagnostic; `cfprefsd` policy remains source of truth (see Section 1) | Preference domain/key naming or shape could change under `cfprefsd`; parser must never crash or assume enabled |
| TIS register/enable/select/disable/deselect/unregister statuses | `KeyKeyTISStatus` (`ok`, `notFound`, `notEnableCapable`, `notSelectCapable`, `osStatus(Int32)`, `unavailable`), `KeyKeyTISBackend`/`KeyKeySystemTISBackend`, `KeyKeyTISActionExecutor` | Non-zero/unavailable statuses are returned and logged; callers keep typing functional and surface guidance; never invoke `TISDisableInputSource` during `registerAndRequestEnable` (Section 1) | `<TIS operation> failed (<status>); continuing with safe fallback` | A future OS may deny registration/enablement or return new `OSStatus` codes; guidance must remain actionable |
| `TISCreateInputSourceList` / primary source discovery | `KeyKeySystemTISBackend.createInputSourceList` / `currentInputSource` | Optional list/current-source handling; missing/empty list returns an empty outcome with diagnostic and filters unexpected null/empty entries; no crash | `TISCreateInputSourceList returned unavailable/empty list; using empty source list fallback`; missing current source treated as none | List shape/ordering may change; discovery is advisory and must not be assumed complete |
| HIToolbox pasteboard caches `AppleEnabledInputSourcesPasteboard`, `AppleInputSourcesInUIOrderPasteboard` | `KeyKeyHIToolboxPasteboardRebuilder` + `KeyKeyPasteboardBackend`; probe private symbols before clearing/rebuilding | If symbols are unavailable, outcome `.unavailable(reason:)` and existing pasteboards stay untouched; tests inject missing resolver and assert no clear/rebuild calls | `.unavailable` reason recorded; never mutates pasteboards on missing capability | Cache names/format are private SPI; future HIToolbox may cache differently, so pasteboard rebuild is only a refresh optimization |
| `com.apple.IntlDataCache.le*` per-container cache flush | `KeyKeyPlatformTooling.flushIntlDataCache()` (shared guard) and guarded script paths in `Tools/build-macos.sh`/`Packaging/macOS/scripts/postinstall` | Only removes guarded wildcard under `DARWIN_USER_CACHE_DIR` matching `/var/folders/*` or `/private/var/folders/*`; missing/odd/outside-guard path or enumeration failure is skipped with diagnostic, never broad deletion | `DARWIN_USER_CACHE_DIR unavailable/outside /var/folders guard; skipping stale IntlDataCache flush`; per-file removal failure continues | Cache location/naming may change; failure to flush is non-fatal for install and typing |
| `lsregister` LaunchServices registration | `KeyKeyPlatformTooling` (`lsregisterPath`, `runToolIfAvailable`, `registerAppWithLaunchServices`) plus script `-x` probes | Probes executable existence before use; absent/non-zero status logs a notice and continues; install never fails solely on LaunchServices refresh | `lsregister unavailable ... skipping LaunchServices registration and continuing` / status diagnostic | Tool path or CLI behavior may change on future macOS; registration is best-effort metadata refresh |
| `#available(macOS 14.0, *)` menu badge (`NSMenuItem.badge`) | `KeyKeyMenuBadgeSupport` runtime availability + selector/class probe (`installBadgeIfSupported`) with injectable probes; compile-time availability guard retained | Unsupported/future-unknown combination omits the badge and keeps the menu item functional; never force-unwraps | `NSMenuItem badge unsupported/unavailable at runtime; omitting badge for '<title>' while keeping menu item functional` | A future AppKit could change badge selector/behavior; menu actions remain keyed by `tag`/`representedObject` (Section 11) |
| `NSWorkspace.openApplication` / opening Preferences or installer | `KeyKeyWorkspaceOpening` + `KeyKeySystemWorkspaceOpener` returning `Result<Void, Error>`; updater opener closure handles failure as `launchFailed` | Failure returns typed error and shows guidance; injectable failing opener tests cover the failure path; never silently claims opened | `NSWorkspace.openApplication failed for <url>: <reason>` and localized updater guidance | A future launch-services failure mode could reject opening; user still has manual-open/verify instructions |
| `NSSound.beep()` | `KeyKeySoundBeeping` protocol + `KeyKeySystemSoundBeep`; `KeyKeyInputController.soundBeeping` | Failing/missing beep never affects key handling or committed text; injectable failing beep tests assert unchanged typing outcome | Sound failure does not alter input results; never aborts key processing | Audio device/API changes are non-critical; beep is optional feedback only |
| Panel `.statusBar` level ordering (`isFloatingPanel` before `level = .statusBar`) | `FloatingBarPanel.swift` + `KeyKeyPanelLevelSupport` / `KeyKeyPanelLevelCapabilities` (fallback contract for Section 4 ordering) | Preserves Section 4 ordering; if `.statusBar` or `isFloatingPanel` capability is unavailable, falls back to `.floating` with diagnostic and marks `usedFallback`; tests cover `panelLevel` | Panel level fallback diagnostic; level remains visible/usable | AppKit window-level semantics could change; regression tests guard the ordering contract |
| Installer/deployer tools `dscl -plist` + `plutil`, `/usr/bin/perl` privilege drop, `SYS_renameatx_np` (`RENAME_SWAP`), `ditto`, `xattr`, `tar`, `chflags`, `codesign`/`pkgutil`/`spctl` | `KeyKeyBundleValidator`/`KeyKeyBundleDeployer`, `Packaging/macOS/scripts/postinstall` (archive/bundle/marker validators), `Tools/build-macos.sh` | Missing required tool (`plutil`, `ditto`, `codesign`, `tar`) produces a clear non-destructive error in strict production paths; existing EXDEV/ENOTSUP/EINVAL/EPERM/EACCES fallback with same-volume `ditto` + backup-swap rollback preserved; never executes staging binaries, never uses `/usr/bin/sudo`, never kills ExtensionKit/TextInput agents | Explicit `[KeyKeyMac postinstall] ERROR: ...` / deployer error with typed reason; previous install left untouched on failure | System tool paths/locales/output formats could change on future macOS; validators parse strictly and fail closed in strict mode |

### 13.1 Manual compatibility checklist for an unknown future macOS

A future macOS release cannot be certified in advance. When testing on a new OS
version or seed, use a spare user account or VM and record the OS build:

1. Install from the packaged `.pkg` (strict production path) and confirm the
   installer validates `KeyKey.app.tgz` entries, the extracted bundle,
   `Info.plist`, the root-owned `expected-signing-class.txt` marker, and the
   signing class before deploy; confirm the previous install is preserved on an
   induced failure.
2. Launch `KeyKey.app`, register/select the input source, and type in several
   apps; confirm typing/candidates/panel level still work and check Console/`NSLog`
   for fallback diagnostics (HIToolbox dlopen/symbols, TIS properties/prefs/
   statuses, pasteboard rebuild, cache flush, `lsregister`, menu badge,
   `NSWorkspace` open, beep, panel level).
3. Open Preferences, change and save settings, verify owner-only permissions on
   the user data tree and phrase SQLite sidecars (Section 15), and verify the
   non-modal residual warning appears only when migration reports issues.
4. Exercise **Check for Updates** and confirm behavior matches the actual
   `updateAuthenticityMode` (default `unsigned-unkeyed` refuses unverified
   updates; project-signed verifies the statement against the pinned key).
5. Re-verify SHA-256-first trust guidance and Gatekeeper behavior; never disable
   Gatekeeper globally. If a capability is unavailable, confirm degraded behavior
   is non-crashing and clearly diagnosed rather than claiming full support.
6. Do not claim an untested or partially degraded OS is certified; document the
   OS build, observed fallbacks, and any manual workaround.

## 14. Installer Placement Validation & Quarantine Guarantees

- **Hidden Truth:** A packaged installer, an updater download, and a local
  `--install-user` deployment all cross a trust boundary where malformed, partial,
  symlinked, traversing, wrong-identity, or wrong-signing-class content can be
  presented. Mutating the target before validation, extracting archives before
  checking entries, or stripping quarantine broadly turns a bad input into data
  loss or an unsafe install. Validation must happen **before any target
  mutation**, with atomic swap/rollback preserving the previous installation.
- **Rule:** Keep validate-before-modify at every placement entry point —
  `KeyKeyBundleDeployer.deployBundleAtomically`, `KeyKey --deploy-bundle`,
  `Tools/build-macos.sh --install-user`, `preinstall`/`postinstall`, and updater
  staging — and preserve no-`/usr/bin/sudo`, no staging-binary execution, and
  no-kill of ExtensionKit/TextInput agents (Sections 2, 5, 7).

### 14.1 Bundle validation and atomic deployment

- `KeyKeyBundleValidator.validateStagedBundle` (Shared,
  `MacOS/Shared/KeyKeyBundleValidation.swift`) validates before deployment:
  staged path exists as a real directory and is not a symlink; bounded no-follow
  walk (50,000 entries / depth 64 / total-size cap) rejects symlinks, sockets,
  FIFOs, and devices; required structure `Contents/MacOS/KeyKey` (regular,
  owner-executable), `Contents/Info.plist` (valid dict, bundle identifier
  `com.keithli.inputmethod.KeyKey`, executable `KeyKey`, semver version), and
  nested `Contents/SharedSupport/KeyKeyPreferences.app` executable and
  `Info.plist` when required or present (a missing nested `Info.plist` fails as
  `missingInfoPlist`); signing class is derived with the Security framework
  (`SecStaticCodeCreateWithPath`, `SecCodeCopySigningInformation`,
  `SecStaticCodeCheckValidity`) and checked against the expected class
  (`adHocOrUnsigned` accepts ad-hoc/unsigned and never claims signed;
  `developerID` accepts only a valid non-ad-hoc Developer ID signature that
  also satisfies the Developer ID Application certificate requirement via
  `SecRequirementCreateWithString`; `any` accepts ad-hoc or Developer ID but
  rejects invalid). Failures return
  typed errors (`missing`, `notDirectory`, `symlinkRejected`, `unsafeEntry`,
  `missingExecutable`, `notExecutable`, `missingInfoPlist`,
  `invalidInfoPlist`, `identityMismatch`, `versionMismatch`,
  `signatureClassMismatch`, `tooLarge`, `unreadable`, `targetInvalid`).
- `KeyKeyBundleDeployer.deployBundleAtomically` validates both the staged bundle
  and the target (`validateDeploymentTarget`: absolute path, no `.`/`..`, no
  symlink parents, existing target must be a real directory not symlink/file/
  device, staged/target distinct and not nested, and staged/target device+inode
  alias check) **before** creating the parent directory or clearing
  `UF_IMMUTABLE`. Deployment then uses a same-volume
  sibling copy/rename (`ditto`) with Darwin `SYS_renameatx_np` (`RENAME_SWAP`)
  and EXDEV/ENOTSUP/EINVAL/EPERM/EACCES fallbacks plus backup-swap rollback;
  after swap it verifies the deployed executable/Info.plist and rolls back on
  verification failure. Staging is cleaned on success and failure; the previous
  installation and user data are never deleted on a validation failure.
- `build-macos.sh --install-user` stages a private `0700` directory and invokes
  the freshly built app's `--deploy-bundle` with `--expect-signing adhoc`
  (unsigned) or `--expect-signing developer-id` (signed); the CLI also accepts
  the `KEYKEY_EXPECT_SIGNING_CLASS` environment variable. The staged copy is
  never executed.
- `preinstall` stops running KeyKey/KeyKeyPreferences processes only; it does not
  touch user data and never kills ExtensionKit or TextInput agents.

### 14.2 Installer archive preflight, marker, and scoped quarantine

- `postinstall` validates the root-staged archive
  `/Library/Application Support/KeyKeyMac/KeyKey.app.tgz` before extraction:
  path is inside the app staging directory, regular and non-symlink, non-empty
  and bounded (archive 4 GiB, per-entry 2 GiB, total 4 GiB, 50,000 entries, path
  length 4096). It streams `tar -tvzf` directly into the bounded validator so
  entry-count/size/path-length limits are enforced as entries arrive (stopping the
  producer on rejection while keeping tar stderr distinguishable), and its
  whitelist rejects absolute paths, traversal (`..`), symlinks (`l`), hardlinks
  (`h`), devices/FIFOs (`b`/`c`/`p`), unexpected top-level entries (only
  `KeyKey.app/...`), and any count/size/length excess **before** extraction or
  target mutation.
- Extraction runs as the owning user into a private `0700` `mktemp -d` under
  `~/Library/Caches`. The extracted `KeyKey.app` is validated again (real
  directory, no symlinks, no special files, bounded entries/depth, required
  executable regular+executable, nested Preferences executable, `Info.plist`
  identity/executable/version via `plutil -lint` and `plutil -extract ... raw`).
- The expected signing class comes from the root-owned payload marker
  `/Library/Application Support/KeyKeyMac/expected-signing-class.txt`, generated
  by `Tools/build-macos.sh --package`: `adhoc` for unsigned builds,
  `developer-id` for signed/notarized builds. The marker must exist, be a
  regular non-symlink root-owned readable file of bounded size containing exactly
  `adhoc` or `developer-id`; missing/invalid markers fail closed in strict
  production mode. Under `developer-id`, `codesign --verify --deep --strict` must
  succeed, inspection must show Developer ID Application authority, the Apple
  Developer ID Application certificate-chain requirement must pass via
  `--test-requirement='=anchor apple generic and certificate ...'`, and hardened
  runtime must be present; under `adhoc`, `codesign --verify --deep --strict`
  must succeed and the bundle is never labeled signed/notarized.
- **Quarantine is scoped strictly after validation:** `xattr -d
  com.apple.quarantine` is applied only to the validated app-internal staging
  archive and `xattr -dr com.apple.quarantine` only to the validated staged
  `KeyKey.app` under `~/Library/Caches` immediately before deployment. It is
  never applied to user downloads, arbitrary paths, or global locations; removal
  failure is non-fatal with a diagnostic. Documentation and guidance never
  recommend disabling Gatekeeper globally; users verify SHA-256 first and then
  use right-click **Open** or **System Settings → Privacy & Security → Open
  Anyway**, or build from source. The deploy helper retains the previous bundle
  in a user-owned `.KeyKey.retain.*` directory until post-deployment
  verification succeeds and restores it on verification failure (including the
  EXDEV/sibling/backup-swap fallback paths); a fresh install removes the
  unverified bundle. If a retention move and its reverse-swap rollback both fail,
  the deployer exits with the dedicated rollback-failure status (97), preserves
  the previous bundle at its recovery path, and the caller keeps staging/retain
  directories instead of deleting the only previous copy.

### 14.3 Updater staging and honest signing-mode separation

- Updater placement validates before creating the staging directory/file: in
  `project-signed` mode it downloads and verifies the `KeyKeyMac-UpdateAuth.json`
  statement first (16 KiB cap, canonical bytes, pinned key fingerprint, channel/
  tag/version/asset/manifest-digest/installer-digest bindings), then verifies
  `SHA256SUMS.txt` (1 MiB cap) and the installer download (non-empty, 128 MiB
  cap, digest equality) before creating a `0700` `KeyKeyMac-Update-*` directory
  under the resolved staging base and atomically writing the installer as a
  `0600` regular file. Existing/symlinked staging paths are refused, failures
  clean up, and cleanup/stale sweeps touch only direct app-owned prefix
  directories. `unsigned-unkeyed` builds refuse before any download or staging.
  The updater never mutates the installed bundle; it only stages and requires an
  explicit **Open Installer** action (never auto-opens); a successful handoff
  consumes the ready UI state and marks the staged directory with a handoff
  timestamp so cancel/new-check/new-download, app termination, and next-launch
  stale cleanup preserve it for a 300-second Installer.app grace period before
  removal; unopened staged artifacts are still cleaned immediately, and launch
  failure reports `launchFailed` and cleans up (guidance directs users to check
  for updates/download again or use the release page). Each staging directory
  also records its owning Preferences PID (`.KeyKey.installer-owner`), so stale
  cleanup in another instance preserves a live instance's verified-ready
  package (a dead PID's directory is removed). Phrase-row strings and symbol
  category item counts are bounded by remaining payload bytes rather than fixed
  caps that would hide an entire list/category. Owner-only `0600` is re-enforced
  after successful FFI `kk_plist_write` calls as well as Swift atomic writes.
- **Honest labeling:** `dist/SIGNING_MODE` records `unsigned-unnotarized` or
  `signed-notarized` from actual build checks;
  `Tools/release/verify-signed-artifacts.sh` in unsigned mode skips only
  signature/notarization checks with an explicit `[UNSIGNED]` notice and never
  invokes signing tools, while signed mode requires Developer ID signature,
  notarization `Accepted`, stapler validation, and Gatekeeper assessment on both
  `.pkg` and `.dmg`. Apple signing status (and its expected Gatekeeper warning
  for unsigned builds) is separate from the project update-authenticity mode
  (`unsigned-unkeyed` vs `project-signed`); neither implies the other.

## 15. Owner-Only Local Data Permissions & Safe Migration

- **Hidden Truth:** Other local accounts can read process-umask-created files
  (`0644`) under `~/Library/Application Support/KeyKey`, and SQLite creates
  `-wal`/`-shm`/`-journal` sidecars from the shared Rust engine with process
  umask. Broad permission preservation, chmod-following-symlinks, or deleting/
  truncating data to "fix" permissions causes data loss or leaks. POSIX `0600`/
  `0700` also does not override explicit extended ACL grants, and immutable/
  root-owned entries cannot always be tightened by the user.
- **Rule:** App-owned user data directories are `0700` and regular files are
  `0600`, created owner-only from the first open; migration is bounded,
  idempotent, non-destructive, and reports residual ACL/hardlink/unwritable/
  incomplete conditions honestly without blocking app startup or typing.

### 15.1 Contract and creation/replacement guarantees

- **Scope:** the app-owned user data root (default
  `~/Library/Application Support/KeyKey`, plus explicit override directories via
  API/`KEYKEY_USER_DIR`/`KEYKEYWIN_USER_DIR`) is owner-only. Bundled read-only
  resources (`resolveDataDir`) and user-selected import/export files are never
  modified or chmodded.
- **Covered data:** preference `.plist` files, `UserCannedMessages.plist`,
  `CustomAssociatedPhrases.txt`, `CustomEnglishTranslation.txt`, the
  `.keykey_reload_gen` reload marker, installed custom `.cin` tables, and
  `SmartMandarinUserData.db` plus `-wal`, `-shm`, `-journal`, and `.epoch`
  sidecars.
- **Creation and replacement:** `KeyKeyPlistStore.writeDataAtomic`/
  `writeTextAtomic` (and `CinHelper`/`PreferencesStore` via the same single
  source of truth) ensure parent directories are `0700`, open the staging temp
  with `O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC` mode `0600` and `fchmod`
  it to `0600` before writing payload, `fsync`, rename, and fsync the parent.
  Final destinations are always `0600`: existing broader modes (`0644`/`0666`)
  are tightened, never widened, and setuid/setgid/sticky bits are stripped. Temp
  files are cleaned up on failure.

### 15.2 Bounded non-destructive migration

- `KeyKeyUserDataPermissions.migrateUserDataTree` runs on IME startup after CLI
  modes have returned (`MacOS/IME/main.swift`) and on Preferences load
  (`PreferencesStore`). It is an iterative walk from the resolved root that
  classifies entries with `lstat`/`fstatat` and tightens only real directories
  (opened `O_RDONLY|O_NOFOLLOW|O_DIRECTORY`, `fchmod(fd, 0700)`) and regular files
  (opened `O_RDONLY|O_NOFOLLOW` where possible, `fchmod(fd, 0600)`).
- It never follows symlinks, never chmods hard-linked regular files
  (`st_nlink > 1`), non-regular entries (sockets/FIFOs/devices), or entries owned
  by another uid/root; it never chmods parents above the root, never deletes,
  truncates, moves, renames, or clears flags to force a chmod. `ENOENT`/
  concurrent changes are handled safely; already-correct entries are not
  chmodded, making reruns idempotent with an empty changed set.
- Limits default to 20,000 entries and 2.0 seconds and can be overridden with
  `KEYKEY_PERMISSION_MIGRATION_MAX_ENTRIES` and
  `KEYKEY_PERMISSION_MIGRATION_MAX_SECONDS` (invalid/zero/negative/non-finite
  values fall back to safe defaults). On a cap the walk stops and reports
  `incomplete`, `stopReason` (`none`/`maxEntries`/`maxSeconds`),
  `processedEntries`, and `durationSeconds`; path lists are capped with
  `pathsTruncated` while matching `*Count` totals remain complete.
- Structured report fields include `changedPaths`/`changedCount`,
  `skippedSymlinks`, `skippedHardlinks`, `skippedNonRegular`, `failures
  [(path, errno, step)]`, `residualACLPaths`/`residualACLCount`, `incomplete`,
  and `durationSeconds`; it never contains file contents or secrets.
- Diagnostics are a concise `NSLog` summary (redacted/relative paths and counts)
  plus a localized non-modal Preferences warning when `hasIssues`; data is never
  deleted and the app remains usable.

### 15.3 SQLite sidecars and honest residuals

- The shared Rust engine (`EngineRust/src/user_db.rs`, read-only downstream
  mirror) creates the phrase DB and sidecars with process umask. The macOS layer
  ensures the `OVIMMandarinPackage` parent directory is `0700` before engine
  open (directory traversal block) and calls
  `KeyKeyUserDataPermissions.tightenSQLiteArtifacts` immediately after
  `kk_runtime_create`, after reload/save operations, after mutating phrase-bridge
  calls (under the runtime/bridge locks), and at startup to tighten the DB,
  `-wal`, `-shm`, `-journal`, `.epoch` sidecars, and parent directory to `0600`/
  `0700`. A rejected parent (symlink, non-directory, foreign owner, failed
  tightening) returns the failure report immediately without processing
  children; accepted parents are pinned with an `O_NOFOLLOW | O_DIRECTORY`
  descriptor and child artifacts are checked/tightened via `fstatat` plus
  `fchmodat(..., AT_SYMLINK_NOFOLLOW)` relative to that descriptor without ever
  opening the live SQLite DB/WAL/SHM files (closing a descriptor would drop the
  process's POSIX record locks); ACL residuals use the path-based no-follow
  check.
- **Documented residual window:** because sidecars are created by the shared
  Rust code, a millisecond-scale `0644` create-to-chmod window can exist on disk
  before wrapper tightening; the `0700` parent directory prevents other local
  accounts from traversing/listing inside it. A future upstream change to set
  modes natively belongs in `keithligh/KeyKeyWin` and is preserved with sync
  guards, not edited here. `PERSIST_WAL = 1` and 0-byte `-wal` semantics from
  Section 10 are preserved.
- **Residual limitations (reported, never overclaimed):** explicit extended ACLs
  may grant access despite `0600` POSIX mode and are reported in
  `residualACLPaths`/`residualACLCount` without stripping them; hard links are
  skipped; root-owned, unwritable, or immutable entries fail with recorded
  `(path, errno, step)` and are left untouched (immutable flags are never cleared
  to force chmod); a full report with issues is truthfully disclosed as not
  fully owner-only.
- **Installer repair and uninstaller preservation:** `PERL_HEAL_ROOT_DIRS` in
  `Packaging/macOS/scripts/postinstall` repairs only legacy `uid 0` `~/Library`,
  `~/Library/Input Methods`, and `~/Library/Caches` directories using
  `O_RDONLY|O_NOFOLLOW|O_DIRECTORY` descriptor-pinned `fchown`/`fchmod(..., mode |
  0700)`; it never touches the user data root. `Packaging/macOS/Uninstall
  KeyKeyMac.command` preserves `~/Library/Application Support/KeyKey` by default
  and removes it only with explicit `--purge-user-data`; `--self-test <dir>`
  verifies both paths.
- **Enforcement:** isolated temp-root tests in
  `MacOS/Tests/KeyKeyM2DataPermissionTests.swift` cover fresh/replacement modes,
  SQLite sidecars, symlink/hardlink/non-regular/outside-root/ACL/unwritable/
  immutable edges, idempotence, and byte-for-byte content preservation without
  touching the real home.
