# Contributing

Bug reports, fixes and new features are welcome.

1. **Start from the original.** New behaviour should match how GalaxyNet worked, from the *GalaxyNet HelpDesk* reference or the archived sites. Where the revival differs, say so in the README's [Where this differs from the original](README.md#where-this-differs-from-the-original).
2. Open an issue for substantial changes, then create a branch named `<type>/<short-kebab-description>`, for example `feature/nick-expiry` or `fix/ns-pass-check`.
3. Keep the network's settings in `.env`. Nothing names `galaxynet.cc`, a server or a channel directly: read it from `.env` through `scripts/network-defaults.sh`, the Anope placeholders or `web/src/lib/network.ts`. A new setting goes in both `.env` and `.env.example`, in the same place (`scripts/check-env.sh` checks it).
4. Code rules:
   - Services: `anope/modules/*.cpp` must build against Anope 2.0.21 without warnings.
   - Website: must pass `cd web && npm run build` (it runs `astro check` first).
   - Never commit `secrets/`, certificates or `.test/`. Never log passwords.
5. Add or update tests with the change:
   - Services: `test/commands_test.sh` for commands, `test/edge_test.py` for what each level may not do.
   - Linking and roles: `test/link_test.py`, `test/multihub_test.sh`, `test/policy_test.sh`.
   - Use throwaway nicks and channels; test networks only for the suites that empty the services database.
6. Update the guides in `docs/` and `OPERS.md`, and add an entry under **[Unreleased]** in `CHANGELOG.md`. Write Markdown in the repository style: one H1, each paragraph and list item on one line, tables with `| --- |` separators, bold lead-ins, and links to related documents.
7. Commit as yourself with a short imperative subject and a wrapped body that explains what changed and why.
8. Open a pull request with a `## Changes` section of up to three bullets and a `## Verification` paragraph that states which checks ran and what remains untested.
