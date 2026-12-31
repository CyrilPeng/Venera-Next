# Contributing

Default Chinese version: [CONTRIBUTING.md](CONTRIBUTING.md)

Thank you for your interest in VeneraNext. This project maintains the reader, extension runtime and [Windows subtitle editor](tool/comic_subtitles/README.md#english-quick-start). It does not provide, maintain, or troubleshoot comic sources.

## What to Submit

- Reader defects reproducible without a specific source site or title.
- Improvements to reading modes, local comics, WebDAV, archives, sync, settings, platform builds, and documentation.
- Subtitle display or editor defects. Identify the affected program and try the [Mountain Path sample](doc/user/comic_subtitles.en.md) first.
- Feature proposals with a clear use case, implementation boundary, and verification approach.

## What Not to Submit

Do not report source-site content, search results, title availability, missing chapters, image availability, or copyright issues. Report those to the relevant extension, source site, or network provider.

## Submitting Issues

Use the [categorized forms](https://github.com/CyrilPeng/Venera-Next/issues/new/choose) for crashes, reader performance, local data, network/WebDAV, UI/interaction or features. Report one independent problem per Issue and describe a trigger and symptom in the title.

Crashes, import/data defects and network failures need redacted logs; reader performance needs manual Reading diagnostics. UI reports and feature requests do not require logs. Explain unavailable diagnostics and provide alternative evidence. Deterministic checks update the same comment when missing information is supplied; they do not close Issues or impose new forms on historical reports. See the [reporting guide](doc/user/issue_reporting.en.md).

## Translation Contributions

The app currently supports Simplified Chinese, Traditional Chinese, English, German, Japanese and Korean. Submit corrections to existing translations directly as a PR, identifying the screen, source text and intended meaning. English source text is also the translation key, so changes must update all language dictionaries. See [Translation Maintenance](doc/development/build.en.md#translation-maintenance) for files, placeholder rules, the glossary and audit commands.

Propose a new language through the [feature request form](https://github.com/CyrilPeng/Venera-Next/issues/new?template=06-enhancement.yaml), or add information to an existing request for that language. Include the following in the use case and proposed solution:

- The language, region and intended identifier, such as a BCP 47 tag; explain differences between regional variants.
- Evidence of demand, primary platforms and the features people use most.
- Whether you can translate, independently review or maintain the language, and the scope you can cover.
- Public translations or terminology references, if available; state when references or reviewers are missing.

Readers familiar with German, Japanese or Korean are welcome to provide native-language review and ongoing maintenance. Critical action meanings have been checked against the source text, but no community native-language reviewer has participated yet. Future languages will be selected based on demand and review capacity before accepting new dictionaries. Machine translation can provide a draft. A reviewer familiar with the language must check the affected data, consequences and actions in deletion, overwrite, backup/restore and error messages. Drafts may arrive in batches; language selection is enabled after dictionaries and acceptance checks are complete.

Translation PRs identify the source commit, completed and reviewed scope, reviewers, and results for language switching, English fallback, phone/desktop layouts and large text. Build test packages through GitHub Actions from the corresponding commit and link the run; linguistic and layout feedback must refer to the same text revision. Comic-source script translations belong to their respective maintainers, and translating the app interface does not translate source-site content.

## Development Requirements

Use the repository's Flutter version and resolve dependencies from the lock file:

```bash
flutter pub get --enforce-lockfile
```

Follow [Running and Maintaining Tests](doc/development/testing.en.md) to prepare native libraries on the applicable host, run the complete ownership manifest, and read CI evidence. New platform/native cases update their execution owner and reviewed skip declarations; merges/removals identify replacement coverage.

Run at least these checks before submitting:

```bash
python .github/scripts/release_version.py --check
python .github/scripts/check_structure_imports.py
python .github/scripts/check_architecture_dependencies.py
python .github/scripts/test_suites.py --strict-imports --output build/test-audit/inventory.json
python -m unittest discover -s .github/scripts/tests -p "test_*.py"
flutter analyze --no-pub --fatal-infos --fatal-warnings
python .github/scripts/run_flutter_tests.py --suite default --coverage --output build/test-audit/default
git diff --check
```

For changes limited to Issue forms, Python automation and related documentation, run the Python tests, version/structure checks and `git diff --check` locally. The existing PR quality workflow verifies Flutter analysis, the complete test suite and platform gates.

New dependencies must document their source, version or commit, rationale, license, upstream status, and alternatives. Do not add `any` dependencies or unfixed Git branches. See [Dependency Governance](doc/development/dependencies.en.md).

Keep commits focused and use `<type>(<scope>): <Chinese description>` Conventional Commits messages.

Update the relevant record before committing. Describe features, user-visible fixes, and upgrade guidance in the [changelog](CHANGELOG.md). Record implementation details, dependencies, build changes, and test maintenance in the [engineering changelog](ENGINEERING_CHANGELOG.md).

Use level-two version headings in both files, with level-three headings such as Added, Improved, and Fixed. Consolidate overlapping entries before release and summarize the changes the version delivers.

## Binary files

Keep website images, store screenshots, and app icons with their source code. Write generated pages, sample CBZ files, and local previews to the ignored `build/` directory for Pages deployment or Actions previews. Use Actions artifacts for test installers and GitHub Releases for official installers. If builds need large source assets, publish them in a separate assets repository and pin their versions, filenames, and SHA-256 digests for Actions to verify.

`Binary file guard` checks every commit introduced by a pull request. New or replaced binaries must be at most 2 MiB. Installers and archives fail the check. Archive fixtures up to 64 KiB may be committed under `test/fixtures/`, `packages/venera_native/test/fixtures/`, or `spec/comic-subtitles/fixtures/`. Remove an accidentally committed file from the commits that introduced it. A later deletion still leaves the earlier commit visible to the check.

Run the same check locally after committing and before pushing.

```bash
python .github/scripts/check_binary_files.py --base origin/main
```

## Pull Requests

Describe the problem, approach, affected areas, test commands, and unverified platforms. Data migrations, release changes, and dependency upgrades must include a rollback path.

Do not create public Issues for security vulnerabilities. See the [Security Policy](SECURITY.md) and follow the [Code of Conduct](CODE_OF_CONDUCT.md).
