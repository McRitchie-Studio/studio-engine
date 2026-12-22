- **`studio/_page_header` no longer takes `actions_html:`.** It was deprecated on 2026-11-06
  for one release and no consumer passes it. The strict locals now refuse it, so a render
  that still passes it raises. Move each control to `tabs:` or `anchors:`, `menu:`,
  `action:` or `tools_html:` (docs/PAGE_HEADER.md). `Studio::PageHeader.warning_enabled?`
  and `.deprecate_actions_html` stay as inert methods so a consumer test that stubs them
  keeps passing; drop the stub before their ledger row expires on 2027-01-18.
- **`Studio::EmailImage` is gone.** Use `Studio::EmailCatalog`; it has the same methods.
  No consumer's `accepted` names the old alias.
