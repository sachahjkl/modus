package site

import "core:strings"
import "core:testing"

@(test)
site_lex_skill_generates_concise_agent_guide_and_robot_card :: proc(t: ^testing.T) {
	md := site_lex_skill_markdown(SITE_ADDRESS)
	testing.expect(t, strings.has_prefix(md, "---\nname: lex\n"))
	testing.expect(t, strings.contains(md, "console"))
	testing.expect(t, strings.contains(md, "declaration"))
	testing.expect(t, strings.contains(md, "Unit_Mismatch"))
	testing.expect(t, strings.contains(md, "modustool lex fmt"))
	testing.expect(t, strings.contains(md, "https://modus.systems/docs/guides/LEX/"))
	testing.expect(t, len(md) < 8192)

	// Robot section uses Lucide `bot` icon, links to lex/SKILL.md, and exposes
	// a copyable prompt pointing to https://modus.systems/lex/SKILL.md.
	site: Site
	site.address = SITE_ADDRESS
	card := site_lex_agent_section_html(&site, "docs/guides/LEX/index.html")
	testing.expect(t, strings.contains(card, "lex-agent"))
	testing.expect(t, strings.contains(card, `M12 8V4H8`))
	testing.expect(t, strings.contains(card, `href="../../../lex/SKILL.md"`))
	testing.expect(t, strings.contains(card, `data-copy-prompt="Read https://modus.systems/lex/SKILL.md`))
	testing.expect(t, strings.contains(card, `class="lex-agent-copy"`))

	// Script wires [data-copy-prompt] cleanly with zero innerHTML.
	script := site_guide_console_script()
	testing.expect(t, strings.contains(script, "[data-copy-prompt]"))
	testing.expect(t, !strings.contains(script, "innerHTML"))
}
