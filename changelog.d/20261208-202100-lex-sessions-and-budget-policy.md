type: Changed

**Data-driven `.lex` configs for sessions and budget policy.** Replaced TSV `resources/sessions` with `resources/sessions.lex` and replaced hardcoded `STRICT_SYSTEM_MODULES`/`ELASTIC_SYSTEM_MODULES` arrays in `budget_policy.fm` with `resources/default_plan.lex` compiled into `default_plan_values` (all user apps and non-sensitive services default to elastic; only `budget_strict = 1` entries are hard-capped).
