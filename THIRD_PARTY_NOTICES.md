# Third-Party Notices

This project is an unofficial native shell and does not redistribute the
DeepSeek Harness source tree or built runtime in this repository. A packaged
application contains a runtime prepared from the upstream project and a Node.js
binary; both are governed by their own licenses below.

## DeepSeek Harness

- Project: DeepSeek Harness (`@deepseek-ai/dsh`), baseline `0.3.0-rc.4`,
  upstream commit `9e7a0955611d0ce6ad198b8b750cbb90ee1d120b` (2026-12-17).
- License: MIT, Copyright (c) 2026 DeepSeek.
- Full license text: `LICENSES/DeepSeek-Harness-LICENSE.txt`.
- Upstream third-party dependency notices:
  `LICENSES/DeepSeek-Harness-THIRD_PARTY_NOTICES.md`.
- The packaged runtime includes additional npm dependencies and native Node
  addons; their license files remain in the runtime tree and are summarized by
  the upstream third-party notices.

## Node.js

- Version used by the build script: `v24.22.3` (`darwin-x64`, checksum verified
  against nodejs.org `SHASUMS256.txt`).
- License: MIT plus third-party licenses included in the Node.js distribution.
- Full license text: `LICENSES/Node-LICENSE.txt`.
- Node.js is not committed to this repository; `scripts/fetch-node.sh` downloads
  and verifies it into `.build/` when preparing a build.

## Official macOS icon

- Source: upstream `apps/desktop/resources/icon-macos.png`, converted locally to
  `Resources/AppIcon.icns`.
- Copyright/trademark: DeepSeek. Included in this prototype for evaluation;
  see `NOTICE` for public-distribution conditions.

## Test fixtures

- All runtime/CLI test fixtures are synthetic temporary files created by the
  test suite. No user credentials, sessions, or personal files are included.
