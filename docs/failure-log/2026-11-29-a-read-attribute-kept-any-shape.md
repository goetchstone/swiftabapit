# 2026-11-29 — A read attribute kept a value of any shape

- **Symptom:** a review found that a list or an object under any of an audit event's 12 common attributes was kept as it came (a
  webhook URL in one reached the Activity inspector and its CSV), that `Webhook` and `WebhookDelivery` kept a list or an object
  under an attribute they read, and that `WebhookEvent` withheld nothing, an attribute Apple adds later included. A string holding
  JSON text, or Python's `str()` of an object, under such an attribute was not read either. The webhook views are shown by no
  screen yet; the Activity inspector and CSV are. Nothing was seen from a tenant.
- **Cause:** each mask was written per key and trusted the value's type: the common attributes were masked only as strings
  named `subjectName` or `actorName`, the webhook views kept what they read whatever its shape, and the event stored its
  resource untouched.
- **Why not caught:** every canary sat in a string, under a key the mask expected.
- **Fix:** https://github.com/goetchstone/swiftabapit/pull/69. A list or an object under a common attribute, or under a webhook or delivery attribute that is a scalar in
  Apple's contract, is withheld whole (`eventTypes` keeps a list of strings); an event withholds what it doesn't read, `payload`
  excepted; a string that starts with `{` or `[` is read through `AuditEvent.containerText`, as a payload string is. The stems
  and the depth bound are the CSV's.
- **Prevention:** `aContainerUnderACommonAttributeIsWithheld`, `aContainerTextUnderACommonAttributeIsReadForSecrets`,
  `aReadAttributeOfAnotherShapeIsWithheld` and `aContainerTextUnderAReadAttributeIsReadForSecrets`, with the mutants in the PR.
  The review of the PR added: a URL in an object's key (the walk masked values, never keys), a response's `httpStatusCode` that
  is not a number, the strings in `eventTypes`, and a withheld container as a one-item list so a withheld state is not read
  as an unknown enum value.
  Not closed: a string where Apple documents a flag or a date still shows as sent, as an unknown enum value does; a string
  that is a secret on its own (`Bearer ...`) under a key that holds no stem is shown, as the CSV shows one; and a
  `WebhookEvent.payload` is shown exactly as sent, so an attribute Apple adds to it later is not walked (the operator's decision
  for the webhook screen; no screen shows these views yet).
