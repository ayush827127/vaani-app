# Flutter app

Read [workspace instructions](../AGENTS.md) and [next task](../context/NEXT_TASK.md). Use existing tokens, components, ARB localization and semantics. Keep 48 dp controls, WCAG AA contrast and layouts usable at 2.0x font in English and Hindi, light and dark.

Keep money arithmetic, save/stock/ledger atomicity and sync semantics intact. Use existing invoice and ledger records for financial history. Keep original invoice actions available. Record test counts and pending QA hardware checks separately.

Flutter compatibility notes from the handover: use `CardThemeData`, alias `package:path` as `p` where using `BuildContext`, use double bounds for double clamps and use `SpeechListenOptions` for speech options. Check installed versions before changing tooling.
