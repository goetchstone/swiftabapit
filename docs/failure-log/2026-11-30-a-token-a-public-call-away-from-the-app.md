# 2026-11-30 — A bearer token was one public call away from the app

- **Symptom:** a review found `Authorizer`, `TokenBroker.headers(for:)` and `invalidate(rejected:)` were `public`. Code outside
  AbapitKit that built a second broker could read a bearer token as a `String`. Nothing in the app did: no view can reach the
  app's own broker, and a Release app has no transport to build another from. No token was exposed.
- **Cause:** the protocol stayed public when `HTTPClient.read` became `package`.
- **Why not caught:** the boundary tests held `Secret.bytes` and the read builders, not what a `Secret` is turned into.
- **Fix:** https://github.com/goetchstone/swiftabapit/pull/70. The protocol and the two broker methods are `package`.
- **Prevention:** `DebugOnlyTests.noCredentialHeaderIsHandedOutsideThePackage` lists every declaration of `headers(for:)` and
  `invalidate(rejected:)` with its modifiers, read across blanks and line breaks, and the protocol's. The first version
  searched for three spellings of `public`, and `public  func`, `public` then `func` on the next line, and `public
  nonisolated func` got past it; so did a `public extension TokenBroker` that wrapped the call under another name. The
  review that found it added `BoundaryTests.onlyTheListedLinesCallACredentialHeader` and `onlyTheListedLinesReadASecretsBytes`,
  which list the lines, and the compiler refuses the call from outside the package.
