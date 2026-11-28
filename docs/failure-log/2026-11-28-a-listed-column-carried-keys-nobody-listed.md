# 2026-11-28 — A listed column carried keys nobody listed

- **Symptom:** a review put a canary under a key inside a listed column's value (a Mosyle device `asset_tag` as an object and
  `username` as a list of objects; a user's and a group's `name` as an object; an Apple user's `phoneNumbers` item) and found it
  in the CSV. The same key at top level was dropped. Nothing was seen from a tenant.
- **Cause:** `CSV.text` read the denylist against column names only, and `CSV.cell` writes a container whole as JSON;
  `MosyleAdapter.device`, `user` and `group` keep a listed raw field whatever its type.
- **Why not caught:** every canary sat under an unlisted top-level key. The 2026-11-11 fix held only the two guessed adapters, and
  the ledger named the user and group lists "the next to hold".
- **Fix:** https://github.com/goetchstone/swiftabapit/pull/68. `CSV.text` passes each listed value through `ExportPolicy.withholdingNested`; `write`, `cell`, `json`,
  `union` and every golden are unchanged. The review of the PR added three: a Mosyle `id` cell is Python's `str()` of an object
  when Mosyle sent one, so `CSV.text` withholds an id that is a container's text (the adapter and its goldens are as they were); a
  string holding JSON text is read and walked; a string cell that starts with a bracket or brace and is not JSON (Python's `str()` of an object: the reconciliation's `serial`) is withheld when it holds a stem; and the stems `passphrase`, `authorization` and `signingkey` join the denylist. Every export, the Reports screen's and the Shortcuts "Get report CSV" file's included,
  goes through `CSV.text`.
- **Prevention:** `aSensitiveKeyInsideACellIsWithheld`, `aSensitiveKeyNestedUnderAListedFieldIsWithheld`, `anIdThatIsAContainerIsWithheld`,
  `jsonTextInsideACellIsWalked` and `theNewStemsAreWithheld`, with the mutants in the PR. Not closed: a nested key with no sensitive stem is still written (bare `key` and `pin` are not stems; Unicode look-alikes the fold
  doesn't map are not read) and the three Mosyle adapters still keep containers; what
  Mosyle sends is for the live check to show.
