- **A deprecation ledger, `config/deprecations.yml`.** One row per shim: its owner, its
  replacement, when it was deprecated and when it expires. After a row's Denver-date
  expiry, `test/lib/deprecation_ledger_test.rb` fails the engine's CI while the row's
  `callers` pattern still matches a file in the engine. The hub keeps the same ledger.
