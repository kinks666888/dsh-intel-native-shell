# Submission Notes for DeepSeek Harness Maintainers

This document is a ready-to-use evaluation brief and GitHub Discussions proposal
for offering DSH Intel Native Shell to the DeepSeek Harness team. It is an
**unofficial prototype** and is not affiliated with, endorsed by, or sponsored
by DeepSeek.

## Upstream baseline

- Repository: `deepseek-ai/deepseek-harness`
- Commit: `9e7a0955611d0ce6ad198b8b750cbb90ee1d120b` (2026-12-17)
- Version: `0.3.0-rc.4`
- License: MIT, Copyright (c) 2026 DeepSeek
- Contribution policy checked: `CONTRIBUTING.zh.md` states that external pull
  requests are not currently accepted; feedback and proposals should go through
  GitHub Discussions.

## What this project is

A self-contained Intel macOS native shell (SwiftUI/AppKit + WKWebView) that
reuses the official `dsh web --host 127.0.0.1 --port 0 --no-open` runtime. It
does not copy the chat UI, agent loop, tools, session store, or Web frontend.

High-value components that may be independently reusable upstream:

1. `Sources/HarnessIntelShellCore/WebCompatScript.swift`
   - Injected at document end in WKWebView.
   - Works around missing CSS Anchor Positioning in older WebKit (macOS 13-15)
     by computing fixed positions for Harness menus and popovers, with viewport
     flipping, clamping, height limits, backing-layer sync, shared custom
     properties, external `anchorRef` trigger fallback, and rAF/timeout fallback.
   - Exits immediately when the engine supports `anchor-name` / `position-anchor`.
2. `Sources/HarnessIntelShellCore/RuntimeUpdater.swift`
   - Optional Ed25519 manifest signature verification.
   - SHA-256 archive verification, `ditto` extraction, isolated `node <entry>
     --version` preflight, atomic `active` symlink switch, pending rollback
     record, Host startup health confirmation, automatic rollback and retry.
   - Background manifest check policy (check only, no auto-download/install).
3. Native shell integrations:
   - dsh CLI wrapper with App-path priority, `/Applications`, `~/Applications`,
     `~/Desktop`, and `mdfind` fallback; install/repair/remove management UI;
     never overwrites foreign `dsh`.
   - Deep link queue (`dsh://`) with UUID events,
     buffering until `didFinish`, deduplication, and same-URL re-delivery.
   - Native file panel, Finder drag/drop validation (8 files / 25 MB / reject
     directories with clear message), `dsh-native-file-drop` fallback.
   - Close-window-stays-running, Dock reopen, quit confirmation, CLI manager,
     diagnostics, notifications with NSAlert fallback.

## Verification status

- `swift test --disable-sandbox`: **25 tests passed**, 1 conditional test
  skipped when `DSH_TEST_REAL_APP` is not set.
- Real-App integration: CLI wrapper running bundled runtime `dsh --help` passes.
- 0.3.0-rc.4 loopback: `dsh web` with Node v24.22.3 returns HTTP 200 after
  cookie redirect and serves the Harness HTML/JS.
- App launch: full Harness UI rendered; deep link wakes/focuses the same single
  instance; Host abnormal exit produces the NSAlert fallback.
- WKWebView probes on the real Harness page confirmed fixed positions for the
  model menu, mode menu, "more" menu, and workspace picker menu.
- Packaging: `codesign --verify --deep --strict`, `plutil -lint`, x86_64 checks
  passed; App ~893 MB, DMG ~437 MB.
- Not verified: CUA Swift full suite still has upstream failures; attachment
  entry points beyond validation/probe coverage need manual desktop verification;
  quit confirmation/window reopen could not be scripted because the build host
  lacks Accessibility/Automation permission.

## Known limitations / intentionally out of scope for this prototype

- No official runtime update channel URL or hosted update service; no mandatory
  update policy/UI or progress UI.
- Ad-hoc signing only, no Developer ID or notarization.
- Not an Electron Desktop rewrite; no full Electron IPC/preload parity.
- No native account/Platform embedded views or shortcut management UI.
- Background/other non-menu anchor-positioned panels (stats dialogs, hover
  cards, schedule pickers, etc.) may still need inclusion in the compatibility
  layer if they use CSS `anchor()` directly.
- Local prototype runtime provenance: the tested runtime tree was assembled
  from local upstream `.build/current-runtime` artifacts; missing workspace
  packages were copied and escaping symlinks localized. The runtime is not
  committed to this repository. For official evaluation, regenerate the runtime
  with upstream's production tooling and pass it via `DSH_RUNTIME_ROOT`.

## Licensing and branding

- Project code: MIT (`LICENSE`).
- Upstream DeepSeek Harness license and third-party notices are included under
  `LICENSES/`.
- Public community edition identity: app display name "DSH Intel Shell",
  bundle ID `io.github.kinks666888.dsh-intel-shell`, original project icon
  (`Resources/AppIcon.icns` generated from `Resources/AppIcon-source.png`), and a
  `dsh://`-only URL scheme. No DeepSeek logos or official icon assets are
  bundled. "DeepSeek Harness" is used only descriptively per upstream
  `BRAND_GUIDELINES.zh.md`.
- No API keys, tokens, sessions, or user configuration are included in the
  repository or tests.

## Suggested GitHub Discussions post

Public repository: https://github.com/kinks666888/dsh-intel-native-shell

Title: `[Proposal] DSH Intel Native Shell — SwiftUI/WKWebView prototype and reusable WebKit/update components`

```markdown
## Motivation

I built an unofficial Intel macOS native shell around the official `dsh web`
runtime using SwiftUI/AppKit + WKWebView. The goal is not to claim parity with
the official Electron Desktop, but to explore a native WebKit-based shell and
share two components that may be independently useful upstream: a CSS Anchor
Positioning compatibility layer for older WebKit, and a signed runtime-update
package/preflight/rollback flow.

## What is implemented

- Self-contained x86_64 app (DSH Intel Shell) with official dsh 0.3.0-rc.4 runtime and Node v24.22.3
- WKWebView compatibility layer fixing anchored menu positioning (model, mode,
  workspace, more, etc.) on macOS 13-15 WebKit
- Runtime update verification: Ed25519 manifest signature, SHA-256, preflight,
  atomic switch, pending rollback and startup-failure recovery, background check
- dsh CLI install/repair/remove, deep links, native file panel/drop validation,
  notifications, diagnostics, close-window background behavior, quit confirmation
- 25 local Swift tests; loopback, deep-link, CLI, and UI probes validated

## Known limitations

- Ad-hoc signing only; no official update URL/channel, no notarization
- Not an Electron IPC parity implementation; no native account/Platform views
- CUA full test suite still has upstream failures; attachment entry points need
  broader manual verification

## Proposal

I would appreciate feedback on whether the WebKit compatibility script or the
runtime update/rollback design is worth upstreaming as a focused change, and
whether the team is interested in the native shell prototype at all. The repo
is MIT-licensed and follows the upstream brand guidelines; brand assets are
used only as prototype/evaluation material pending permission.
```

## Suggested next steps for maintainers

1. Confirm whether any component (WebKit anchor fallback, updater signature and
   rollback) is useful as a standalone upstream proposal.
2. If a prototype evaluation is desired, provide an upstream-built runtime root
   (`DSH_RUNTIME_ROOT`) and Node v24.22.3; no binary artifacts are required in
   the repo.
3. For any public release, decide branding/icon permissions and release
   signing/notarization ownership; these are intentionally excluded from the
   current prototype.
