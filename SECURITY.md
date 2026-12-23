# Security Policy

## Scope

DSH Intel Native Shell is an unofficial prototype that launches the official
`dsh web` runtime on `127.0.0.1` and displays it in a WKWebView. It is not a
sandboxed App Store application and currently ships with ad-hoc code signing.

## Design notes relevant to review

- The Host binds to loopback only; the app parses the local URL printed by
  `dsh web` and never exposes the Host on external interfaces.
- Runtime update manifests support Ed25519 signatures. When a public key is
  configured (environment, Info.plist, or local `.pub` file), unsigned or
  tampered manifests are rejected. If no public key is configured, signature
  verification is skipped for backward compatibility; deployments should
  configure a public key before enabling remote manifests.
- Downloaded runtime archives are SHA-256 checked when the manifest provides a
  digest, extracted in an isolated staging directory, and preflighted with
  `node <entry> --version` in a temporary HOME before `active` is atomically
  switched. A pending rollback record restores the previous runtime if the Host
  fails to start.
- `DSH_TELEMETRY_DISABLED=1` is set by default for the Host child process unless
  the user explicitly overrides it.
- File drag/drop rejects directories, files over 25 MB, and batches over 8
  files; file contents are not written to logs.
- CLI wrapper installation refuses to overwrite a `dsh` file not created by
  this app.

## Known limitations

- Ad-hoc code signing and no notarization.
- No official runtime update URL or hosted update service is configured.
- Local runtime modification under `.build/current-runtime` used during
  prototype development is described in `SUBMISSION.md`; production builds
  should use an upstream-generated runtime.

## Reporting

Please report security issues privately to the repository maintainers rather
than opening a public issue with exploit details. This project is not an
official DeepSeek repository; do not report issues here as official DeepSeek
vulnerabilities.
