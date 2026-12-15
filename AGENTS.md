# Agent instructions

Read the README's command reference and [ROADMAP.md](ROADMAP.md) before implementation. Rebuild GalaxyNet's behaviour on UnrealIRCd 6 and Anope 2.0; record where the revival differs from the original in the README. Keep every network setting in `.env`, and add each new one to `.env.example` too. Never commit `secrets/`, certificates or `.test/`, and never log passwords. Run the test suites that cover a change before proposing it. Do not claim untested features work.

## Commits and pull requests

- Name branches `<type>/<short-kebab-description>`, for example `feature/nick-expiry` or `fix/ns-pass-check`. Use `feature`, `fix`, `docs`, `chore` or `refactor` as the type. Never use generated or session IDs in branch names.
- Author and commit as kyroskoh <553181+kyroskoh@users.noreply.github.com>. Add no co-author, session or tool trailers to commit messages.
- Do not mention AI assistants or tools in code, comments, documentation, commit messages or pull requests.
- Use a short imperative commit subject and a wrapped body that explains what changed and why.
- Add an entry under **[Unreleased]** in `CHANGELOG.md` for every user-visible change, following Keep a Changelog.
- Write Markdown in the repository style: a single H1, each paragraph and list item on one line (no hard wraps), tables with `| --- |` separators for settings and status, bold lead-ins for list items, and links to related documents. The README keeps its badges, the one-line status, the status table, Support and the footer.
- Title a pull request with a user-facing summary. The body has a `## Changes` section with up to three bullets and a `## Verification` section with one paragraph stating which checks ran and what remains untested. Add no attribution footer.
- Open pull requests for review; the owner merges them.
