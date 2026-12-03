# 2026-12-03 — The text check skipped what it could not read

- **Symptom:** a review found two holes in the hygiene gates. `scripts/check_text.py` caught
  `UnicodeDecodeError` with the errors it meant to skip and went on, so a tracked file with one byte that is not
  UTF-8 was left out of the Trojan Source check. A script holding U+202E exited 1; the same script plus one 0xFF
  byte exited 0, and bash still runs it. CI's tracked-secret grep was case-sensitive and named only `pem`, `p8`
  and `p12`, so `KEY.PEM`, `server.key`, `cert.pfx`, `.env`, `id_ed25519` and `x.mobileprovision` passed it. No
  tracked file matched either, and every blob decoded as UTF-8.
- **Cause:** the skip was written for binary files, and `EXEMPT` already exists for a reviewed exception. The review found no tracked binary file; the
  screenshots arrived later, which is why the PNG rule exists. The grep was written for the names the project then used, with `-E` and no `-i`.
- **Why not caught:** both checks had only the self-test of what they refuse when it is the file's content that
  is wrong; none fed them a file they can't read or a name in another case. `.gitignore` held the same short list,
  so nothing acted before a push to this public repository either. `py_compile` accepts a `.py` with 0xFF in a
  comment.
- **Fix:** `check_text.py` prints `<path>: not valid UTF-8, so this check can't read it` and fails; only a
  submodule, a file deleted in the working tree, or a PNG is skipped. A PNG is skipped only when its name ends
  in `.png` (any case) and its first eight bytes are the PNG signature, so a script can't hide behind either one
  alone; the 31 tracked screenshots are why. The grep reads NUL-terminated names (`git ls-files -z`, because plain output quotes a name with a quote,
  a tab or a non-ASCII byte and the `$` anchor then misses it), ignores case, and adds `pfx`, `key`,
  `mobileprovision`, `keychain`, `env`, `.env.<anything>`, `.envrc`, and the `id_rsa`, `id_ed25519` and `id_ecdsa` names. `.gitignore` lists
  the same names, each letter spelled both ways where git is case-sensitive. `scripts/check_text_selftest.py`
  holds the cases: four not-UTF-8 files (a `.png` without the signature, a script starting with the signature),
  a real `.png` and a binary seed under `Fuzz/corpus/` that still pass, and the names the grep reads from
  `ci.yml` must and must not match.
- **Prevention:** a check that can't read its input fails instead of skipping it. Any binary file other than a
  real PNG that must be tracked is a reviewed entry in `EXEMPT`, not a quiet `continue`. The workflow's grep and `.gitignore` carry the
  same list; a name added to one is added to the other.
