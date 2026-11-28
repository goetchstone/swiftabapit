# 2026-11-28 — A listed column carried keys nobody listed

- **Symptom:** a review put a canary under a key inside a listed column's value (a Mosyle device `asset_tag` as an object and
  `username` as a list of objects; a user's and a group's `name` as an object; an Apple user's `phoneNumbers` item) and found it
  in the CSV. The same key at top level was dropped. Nothing was seen from a tenant.
- **Cause:** `CSV.text` read the denylist against column names only, and `CSV.cell` writes a container whole as JSON;
  `MosyleAdapter.device`, `user` and `group` keep a listed raw field whatever its type.
- **Why not caught:** every canary sat under an unlisted top-level key. The 2026-11-11 fix held only the two guessed adapters, and
  the ledger named the user and group lists "the next to hold".
- **Fix:** this PR. `CSV.text` passes each listed value through `ExportPolicy.withholdingNested`; `write`, `cell`, `json`,
  `union` and every golden are unchanged. Every export, the Reports screen's and the Shortcuts "Get report CSV" file's included,
  goes through `CSV.text`.
- **Prevention:** `aSensitiveKeyInsideACellIsWithheld` and `aSensitiveKeyNestedUnderAListedFieldIsWithheld`, with the mutants in the
  PR. Not closed: a nested key with no sensitive stem is still written and the three Mosyle adapters still keep containers; what
  Mosyle sends is for the live check to show.
