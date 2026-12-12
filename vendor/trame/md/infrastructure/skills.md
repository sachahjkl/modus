# Agent skills

Asked by the user on 2026-11-18. One skill, `trame`, in `skills/trame/SKILL.md`, published by
`tk skills` (`tools/trame/skills.fm`) as an HTTP catalog on the site and as `trame-skills.zip` in each release. How to
install it: [docs/skills.md](../../../docs/skills.md).

## Purpose

A skill gives a coding agent the method and the rules for building a program on Trame at the moment a task
starts, and points it to the guides for each subject.

## Decisions

- **The references are copied when a skill is published, never kept in the repository.** `tk skills` reads each
  `references/<file>` that `SKILL.md` names and copies `docs/<file>` at that moment. So a reference is the page of
  the same commit. A copy committed beside the skill would be a second version of a page that some change forgets.
- **A reference with no source is an error**, in `tk ci` (`skills -check`). A page renamed in `docs/` fails the check
  of the change that renamed it, not the release.
- **A skill is an index with a method, not a summary of the docs.** It holds what the docs do not say in one place:
  the order of the work, the rules that break a program on its first day, and the page to read per subject. What a page
  says stays in the page. A skill that repeats the docs drifts from them at their first change.
- **An HTTP catalog with the toolkit's version.** opencode reads a catalog's `index.json` and keeps the files in a
  cache until a skill's `version` changes. The version is `ui.VERSION`, read from `src/ui/version.fm`: each release
  makes opencode download the skill again, with no number of its own to keep. The site is the catalog
  (`https://trame.froment.software/skills/`), written by `site_build`, so one line of `opencode.json` installs it.
- **The zip is made beside the demos** (`tk demos`, the Release workflow), from the release's tag. Its root holds the
  skill folders, so it unpacks as it is into `~/.config/opencode/skills` or `~/.claude/skills`. It has no `index.json`:
  a folder of skills has none.
- **The frontmatter is checked as YAML would read it.** opencode and Claude Code parse it as YAML. A description with
  `": "` or `" #"` is another YAML value, or none: the check refuses it rather than quote it, so the file stays plain.
  The name must be the folder's: both programs take the skill's id from the folder.
- **A skill is published on purpose.** `SKILLS` lists the skills. A folder of `skills/` that is not in the list is an
  error, so a draft never reaches the catalog.

## Subtle points

- The site is built from master. Between two releases its catalog can hold newer pages under the last release's
  version, and opencode keeps the files it has until the next release. A program pinned to a version takes the zip of
  that release.
- A reference's links to other pages work only when that page is a reference of the same skill. A link out of `docs/`
  (`../src/md/...`) does not resolve in the copy. The agent can still read the toolkit's checkout when it has one.
- `SKILL.md` names its references in code spans, not as Markdown links: `tk doc_check` checks every link of a tracked
  Markdown file, and `references/` exists only in the published copy.

## Refused

- **The references copied into the repository.** See "The references are copied when a skill is published".
- **A skill that repeats the docs.** See "A skill is an index with a method".
- **A version of the skills' own.** It would need a rule for when to raise it. The toolkit's version changes at each
  release, which is when the references change.
