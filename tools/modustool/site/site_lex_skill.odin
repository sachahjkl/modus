// Generated Lex agent skill file (`lex/SKILL.md`) and compact landing-page
// robot prompt section for the Lex guide on `modus.systems`.
package site

import "core:fmt"
import "core:strings"
import "modustool:foundation"

// Path of the generated Lex skill file inside the built site (`https://modus.systems/lex/SKILL.md`).
SITE_LEX_SKILL_FILE :: "lex/SKILL.md"
// Source document whose rendered guide page carries the Lex agent section.
SITE_LEX_GUIDE_SOURCE :: "docs/LEX.md"

// site_lex_skill_url gives the canonical URL of `lex/SKILL.md` for `address`
// (empty address uses the production host `SITE_ADDRESS`).
site_lex_skill_url :: proc(address: string) -> string {
	host := strings.trim_right(address != "" ? address : SITE_ADDRESS, "/")
	return strings.concatenate({host, "/", SITE_LEX_SKILL_FILE}, context.temp_allocator)
}

// site_lex_agent_prompt gives the copyable agent prompt pointing to `SKILL.md`.
site_lex_agent_prompt :: proc(address: string) -> string {
	return fmt.tprintf("Read %s before writing or editing Lex code or .lex files.", site_lex_skill_url(address))
}

// site_lex_skill_markdown generates the concise, self-contained Lex `SKILL.md`
// document for AI coding agents.
site_lex_skill_markdown :: proc(address: string) -> string {
	host := strings.trim_right(address != "" ? address : SITE_ADDRESS, "/")
	guide_url := strings.concatenate({host, "/docs/guides/LEX/"}, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "---\n")
	strings.write_string(&b, "name: lex\n")
	strings.write_string(&b, "description: Write, format, lint, and evaluate Lex expressions and pure declarative .lex files (plans, recipes, and lexicons) for modus.\n")
	strings.write_string(&b, "---\n\n")
	strings.write_string(&b, "# Lex\n\n")
	strings.write_string(&b, "Lex is one typed language with two closed evaluation modes served by one parser and one lazy evaluator:\n\n")
	strings.write_string(&b, "- **`console` mode** (interactive lines, up to 4096 bytes): eager left-to-right evaluation, supports top-level `name = expr`, calls typed exports, commands, and record streams.\n")
	strings.write_string(&b, "- **`declaration` mode** (`.lex` files, up to 16 MiB): pure lazy thunk graph, supports multi-line layout and trailing commas, refuses top-level assignment and all effects (`Effect_Refused`).\n\n")
	strings.write_string(&b, "Full guide: ")
	strings.write_string(&b, guide_url)
	strings.write_string(&b, "\n\n")

	strings.write_string(&b, "## Syntax and reserved words\n\n")
	strings.write_string(&b, "- **Comments**: `//` to end of line only. No block comments.\n")
	strings.write_string(&b, "- **Reserved words (10)**: `_`, `let`, `in`, `with`, `if`, `then`, `else`, `true`, `false`, `match`.\n")
	strings.write_string(&b, "- **Grammar overview**:\n")
	strings.write_string(&b, "  - Pipelines: `expr |> fn` or `expr |> fn(a, _, b)` (placeholder `_` inserts the piped value).\n")
	strings.write_string(&b, "  - Bindings: `let x = 1, { host, port = 8080, ... } = cfg in expr` (destructuring is strict unless `...` is present).\n")
	strings.write_string(&b, "  - Conditionals: `if cond then a else b` (`cond` must be `Boolean`; integers never coerce).\n")
	strings.write_string(&b, "  - Pattern matching: `match v { .ok => 1, { x, ... } if x > 0 => x, _ => 0 }`.\n")
	strings.write_string(&b, "  - Lambdas: `(x, y = 1) => x + y` (up to 12 parameters).\n")
	strings.write_string(&b, "  - Records: `{ a = 1, b }` (punning), `{ for k in list if cond : k = v }` (record comprehension).\n")
	strings.write_string(&b, "  - Strict overrides: `base with { a.b = 2 }` (override-only: every overridden path must exist in `base`).\n\n")

	strings.write_string(&b, "## Values, units, and operators\n\n")
	strings.write_string(&b, "- **Integer**: signed 64-bit, overflow-checked (no wrap). Minimum literal: `-9223372036854775807 - 1`.\n")
	strings.write_string(&b, "- **Integer units**: `bytes`, `KiB`, `MiB`, `pages` (4096 bytes), `blocks`; durations `ns`, `us`, `ms`, `s`.\n")
	strings.write_string(&b, "  - Compatible units convert exactly to the finer unit (`1 MiB + 512 KiB = 1536 KiB`).\n")
	strings.write_string(&b, "  - Incompatible units (`64 MiB + 1`, `1 MiB + 1 ms`, `1 pages + 1 blocks`) fail with `Unit_Mismatch`.\n")
	strings.write_string(&b, "- **Boolean**: `true`, `false`. Logic `&&`, `||`, `!` accept booleans only and short-circuit.\n")
	strings.write_string(&b, "- **Text**: double-quoted UTF-8, escapes `\\\\`, `\\\"`, `\\$`, `\\u{XXXXXX}`, interpolation `\"${expr}\"`.\n")
	strings.write_string(&b, "- **Hash**: `blake3:<64 lowercase hex digits>`.\n")
	strings.write_string(&b, "- **Enum & Flag_Set**: `.member`, `.read | .write` (`|` binds tighter than arithmetic; duplicates refused).\n")
	strings.write_string(&b, "- **Lists**: `[1, 2, 3]`, concatenate with `++`.\n")
	strings.write_string(&b, "- **Coalesce**: `a ?? b` returns `b` only when `a` is absent/empty.\n\n")

	strings.write_string(&b, "## Pure functions and table transforms\n\n")
	strings.write_string(&b, "- **Pure built-ins**: `length`, `map`, `filter`, `fold`, `range`, `merge_deep`, `extend`, `fields`, `values`, `has`, `contains`, `starts_with`, `ends_with`, `split`, `join`, `trim`, `replace`, `min`, `max`, `abs`, `clamp`.\n")
	strings.write_string(&b, "- **Table pipelines (console mode)**: `where(t, field = val)`, `sort(t, field)`, `columns(t, a, b)`, `first(t, n)`, `count(t)`.\n\n")

	strings.write_string(&b, "## Declarations: plans, recipes, and lexicons\n\n")
	strings.write_string(&b, "- `here()` returns the `Tree_Ref` of the current lexicon source tree.\n")
	strings.write_string(&b, "- `import(\"path.lex\")` loads a sibling `.lex` file from the caller-supplied read-only bundle.\n")
	strings.write_string(&b, "- `module(blake3:...)` types a content-addressed module file (`Module_Ref`).\n")
	strings.write_string(&b, "- `recipe(module(blake3:...), { ... })` constructs a lazy build specification (`Recipe_Ref`).\n")
	strings.write_string(&b, "- `store(\"name\", .Read | .Write)` declares a store grant inside `development` or `plan`.\n")
	strings.write_string(&b, "- Tagged top-level records: `plan { ... }` and `lexicon { ... }`.\n\n")

	strings.write_string(&b, "## CLI workflow\n\n")
	strings.write_string(&b, "```sh\n")
	strings.write_string(&b, "modustool lex fmt file.lex\n")
	strings.write_string(&b, "modustool lex lint file.lex\n")
	strings.write_string(&b, "modustool lex eval file.lex\n")
	strings.write_string(&b, "```\n\n")

	strings.write_string(&b, "## Common mistakes to avoid\n\n")
	strings.write_string(&b, "1. **Using `with` to add new fields**: `with` is strict override-only; use `extend(base, extra)` to add keys.\n")
	strings.write_string(&b, "2. **Mixing units and bare integers**: write `64 MiB + 16 MiB`, never `64 MiB + 16`.\n")
	strings.write_string(&b, "3. **Using integers as booleans**: write `if n != 0 then ... else ...`, never `if n then ... else ...`.\n")
	strings.write_string(&b, "4. **Block comments or uppercase hashes**: only `//` comments and lowercase `blake3:` hex are valid.\n")
	strings.write_string(&b, "5. **Top-level assignment in `.lex` files**: use `let ... in ...` instead of `x = 1` in declaration mode.\n")
	return strings.to_string(b)
}

// Lucide `bot` icon SVG (20x20, MIT/ISC Lucide paths).
SITE_LEX_BOT_SVG :: `<svg class="lex-agent-icon" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 8V4H8"/><rect width="16" height="12" x="4" y="8" rx="2"/><path d="M2 14h2"/><path d="M20 14h2"/><path d="M15 13v2"/><path d="M9 13v2"/></svg>`

// site_lex_agent_section_html writes the compact landing-page robot prompt
// section shown on the Lex guide page (`docs/guides/LEX/index.html`).
site_lex_agent_section_html :: proc(site: ^Site, from_page: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	prompt := site_lex_agent_prompt(site.address)
	skill_href := site_file_link(site, from_page, SITE_LEX_SKILL_FILE)
	strings.write_string(&b, "<aside class=\"lex-agent\" aria-label=\"For AI agents\">\n")
	strings.write_string(&b, "<div class=\"lex-agent-head\">\n")
	strings.write_string(&b, "<div class=\"lex-agent-title\">")
	strings.write_string(&b, SITE_LEX_BOT_SVG)
	strings.write_string(&b, "<strong>Hand this to your robot</strong></div>\n")
	strings.write_string(&b, "<a class=\"lex-agent-link\" href=\"")
	foundation.html_escape(&b, skill_href)
	strings.write_string(&b, "\">SKILL.md</a>\n")
	strings.write_string(&b, "</div>\n")
	strings.write_string(&b, "<p class=\"lex-agent-note\">Skip the guesswork. Paste this prompt so your agent reads the Lex spec before touching a <code>.lex</code> file.</p>\n")
	strings.write_string(&b, "<div class=\"lex-agent-prompt\">\n")
	strings.write_string(&b, "<code>")
	foundation.html_escape(&b, prompt)
	strings.write_string(&b, "</code>\n")
	strings.write_string(&b, "<button type=\"button\" class=\"lex-agent-copy\" data-copy-prompt=\"")
	foundation.html_escape(&b, prompt)
	strings.write_string(&b, "\">Copy</button>\n")
	strings.write_string(&b, "</div>\n")
	strings.write_string(&b, "</aside>\n")
	return strings.to_string(b)
}

// site_lex_agent_rules returns the CSS for the compact Lex robot prompt card.
// Button hover/focus/active states are generated centrally by `site_controls.odin`.
site_lex_agent_rules :: proc() -> string {
	return `
/* Compact robot prompt section on the Lex guide page. */
.lex-agent { margin: 16px 0 24px; padding: 12px 16px; border: 1px solid var(--track); border-left: 3px solid var(--accent-process, var(--line)); background: var(--surface); }
.lex-agent-head { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 8px; margin-bottom: 6px; }
.lex-agent-title { display: inline-flex; align-items: center; gap: 8px; font-size: 14px; color: var(--text); }
.lex-agent-icon { flex: none; color: var(--dim); }
.lex-agent-note { margin: 0 0 10px; font-size: 13px; color: var(--dim); }
.lex-agent-prompt { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 8px; padding: 8px 10px; border: 1px solid var(--track); background: var(--card-bottom); }
.lex-agent-prompt code { flex: 1 1 240px; background: none; padding: 0; font-size: 13px; word-break: break-word; }
.lex-agent-copy { display: inline-block; padding: 2px 10px; border: 1px solid var(--track); background: var(--track); color: var(--text); font-family: var(--reading); font-size: 13px; line-height: 22px; cursor: pointer; }
.lex-agent-link { display: inline-block; padding: 2px 10px; border: 1px solid var(--track); background: var(--track); color: var(--text); font-family: var(--reading); font-size: 13px; line-height: 22px; text-decoration: none; cursor: pointer; }
`
}
