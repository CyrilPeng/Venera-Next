# Build and Development

Default Chinese version: [build.zh.md](build.zh.md)

This guide is for developers building, testing, or maintaining VeneraNext from source. For installation and usage, see the root [README](../../README.md).

## Prerequisites

- Flutter `3.41.4`
- Dart `>=3.8.0 <4.0.0`
- JDK `17` for Android builds
- A Rust toolchain; Android builds require the corresponding Android targets
- Native tooling for the target platform, such as Android SDK / NDK, Xcode, Visual Studio, or Linux GTK/WebKit dependencies
- Windows local builds require Developer Mode because the `pdfrx` native assets used by PDF import create symbolic links during the build

Check the Flutter environment first:

```bash
flutter doctor -v
flutter --version
```

## Dependencies

Clone the repository and resolve dependencies from its lock file:

```bash
git clone https://github.com/CyrilPeng/venera-next.git
cd venera-next
flutter pub get --enforce-lockfile
```

Do not delete or regenerate `pubspec.lock` without understanding the dependency changes.

See [Dependency Governance](dependencies.en.md) for Git fork provenance, pinned commits, and upgrade requirements.

### Critical Version Pin

The project uses `rhttp 0.15.1` and must keep `flutter_rust_bridge 2.11.1`. With an incompatible version, a build may succeed while the resulting application cannot access the network and reports:

```text
flutter_rust_bridge has not been initialized
```

Check the pinned version in PowerShell:

```powershell
Select-String pubspec.lock -Pattern "flutter_rust_bridge" -Context 0,6
```

The result must include:

```yaml
version: "2.11.1"
```

## Quality Checks

Prepare the native libraries for your host as described in [Running and Maintaining Tests](testing.en.md), then run at least:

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

For early feedback, run `python .github/scripts/run_flutter_tests.py --partition fast --concurrency 4`. Complete quality validation includes fast, native preparation/sanitizers, three full partitions, and the real TV flavor. The stable `Flutter 测试与覆盖率` gate verifies mandatory results, the file union, actual cases, and provenance before merging `coverage/lcov.info`. Coverage shows modules and critical paths; there is currently no global percentage gate.

PRs retain `依赖安全审查` and `PR 平台冒烟构建`. Relevant Flutter, root test, native, dependency, script, and workflow changes trigger Android mobile/TV Debug builds and Windows native/window regressions; native platform paths also trigger Linux, macOS, and iOS builds. HarmonyOS retains its independently pinned SDK, host, and HAP gates. Documentation changes follow the existing platform path rules; the workflows define exact triggers. Dart formatting checks only modified files. Main continues to require the existing quality, dependency, and platform gates, with direct force-pushes and branch deletion disabled.

## Translation Maintenance

The app supports Simplified Chinese, Traditional Chinese, English, German, Japanese and Korean. The [language registry](../../lib/foundation/app_language.dart) defines settings choices, Flutter locales and translation identifiers. Preferences use `zh-CN`, `zh-TW`, `en-US`, `de-DE`, `ja-JP` and `ko-KR`. Dictionaries and JS `APP.locale` use `zh_CN`, `zh_TW`, `en_US`, `de_DE`, `ja_JP` and `ko_KR`. System locales are matched in preference order, including German, Japanese and Korean regional variants and languages without a region; the app still follows the system by default. Comic-source script dictionaries retain their region/language fallback rules. German, Japanese and Korean do not use the Chinese tag dictionaries.

English source text serves as both the translation key and the default fallback. The Simplified Chinese, Traditional Chinese, German, Japanese and Korean dictionaries in [translation.json](../../assets/translation.json) must have the same keys. Update the call and all dictionaries together when adding or editing text. Use `tlParams` with `@name` placeholders (an ASCII letter followed by letters, digits or underscores), rather than interpolating a translation key. Preserve names and occurrence counts; translators may reorder them. Replacement matches complete names, and unknown keys or parameters retain their original text. Brands, formats, technical abbreviations and natural shared terms may match English; untranslated paragraphs must not stand in for completed translations.

Follow terminology already used in the same feature, such as 画廊／畫廊, 备份／備份 and 覆盖／覆寫. Deletion, overwrite and restore confirmations must retain the affected data, consequences and confirmation meaning. New languages require demand, reviewers, complete dictionaries and component/layout verification before enabling selection.

From `tool/code_audit`, run `dart pub get --enforce-lockfile`, `dart run bin/self_check.dart` and `dart run bin/check_translations.dart ../..`. CI checks complete static keys in multiline, adjacent, escaped, conditional and list expressions, plus dictionary structure, duplicate JSON keys and parameters. Variables and other dynamic targets still require runtime coverage. Resource loading, language switching and English fallback are covered by `test/foundation/translations_test.dart` and the tag/locale regressions.

### Glossary

These terms come from the existing dictionaries and explain feature boundaries. New languages should use natural, consistent terms. Translate complete sentences in the context of the actual screen and action.

| English source | Simplified Chinese | Traditional Chinese | German | Japanese | Korean | Meaning |
| --- | --- | --- | --- | --- | --- | --- |
| Comics | 漫画 | 漫畫 | Comics | 漫画 | 만화 | Works managed or read by the app |
| Comic Source | 漫画源 | 漫畫源 | Comic-Quelle | 漫画ソース | 만화 소스 | An extension providing information about works |
| Favorites | 收藏 | 收藏 | Favoriten | お気に入り | 즐겨찾기 | Works and folders saved by the user |
| History | 历史 | 歷史 | Verlauf | 履歴 | 읽기 기록 | Existing reading records |
| Gallery | 画廊 | 畫廊 | Galerie | ギャラリー | 갤러리 | An image collection, following the source's presentation |
| Continuous | 连续 | 連續 | Fortlaufend | 連続 | 연속 | Scrolling within one chapter |
| Waterfall | 瀑布流 | 瀑布流 | Wasserfall | ウォーターフォール | 워터폴 | Continuous reading across chapters |
| Read later | 稍后阅读 | 稍後閱讀 | Später lesen | あとで読む | 나중에 읽기 | Works saved for future reading |
| Restore | 恢复 | 恢復 | Wiederherstellen | 復元 | 복원 | Restore backed-up data, preserving any overwrite consequences |
| Backup | 备份 | 備份 | Backup | バックアップ | 백업 | A saved copy used for restoration |
| Overwrite | 覆盖 | 覆寫 | Überschreiben | 上書き | 덮어쓰기 | Replace existing data; preserve the affected data and consequences |
| Import | 导入 | 匯入 | Importieren | インポート | 가져오기 | Bring external files or data into the app |
| Export | 导出 | 匯出 | Exportieren | エクスポート | 내보내기 | Write app data to external files |
| Save | 保存 | 儲存 | Speichern | 保存 | 저장 | Save changes or an image; distinct from downloading a whole work |

### New Language Acceptance

See [Translation Contributions](../../CONTRIBUTING.en.md#translation-contributions) for proposals and review participation. When adding a language, maintainers update the language registry, system-language matching, Flutter component support and audit coverage, and assess tag/comic-source fallback. Existing Chinese dictionaries and English fallback remain checked. Per-language dictionary files can be evaluated with the first additions; the current format remains in use.

- Cover all app text from the same source commit, preserve placeholder names/counts, and verify loading, explicit switching, system-language changes and English fallback. Include settings, the reader, favorites, import/export, backup/restore and error messages.
- Record reviewers and reviewed scope. Check deletion, overwrite, restore and error actions explicitly. Dynamic text and real Flutter components still need verification after static audits pass.
- Use GitHub build artifacts from the corresponding commit to check phone, desktop, narrow-screen and large-text settings, menus, confirmations and errors. Record the language, platform, text scale and build run link.
- Enable language selection after dictionary, component and layout acceptance; language maintainers update text as features change.

German, Japanese and Korean layout regressions reuse `test/foundation/translations_test.dart`, covering real settings, menus and overwrite confirmations on phone, landscape and desktop sizes with text scaled to 200%. The quality workflow uploads screenshots and raw test records as `i18n-layout`; component checks do not replace community native-language review or device acceptance. Keep the default `README.md` Chinese and maintain language links and sponsor displays in all five READMEs.

## Android Build

Place local release signing files at:

```text
android/keystore.jks
android/key.properties
```

Example `android/key.properties`:

```properties
storePassword=your store password
keyPassword=your key password
keyAlias=your key alias
storeFile=../keystore.jks
```

Build the APK:

```bash
flutter pub get --enforce-lockfile
flutter build apk --release --flavor mobile
flutter build apk --release --flavor tv
```

Artifacts are written to `build/app/outputs/apk/mobile/release/` and `build/app/outputs/apk/tv/release/`. Explicitly pass `--flavor mobile` or `--flavor tv` for Android. Do not set a global `default-flavor`, which would interfere with the existing iOS/macOS Xcode schemes. Enabling Android in GitHub Actions builds both. See [Android TV Distribution](../distribution/android_tv.en.md) for its separate package, version-code offset, updates, and release checks.

Signing files and passwords are sensitive and must not be committed.

## Desktop and iOS Builds

With the native toolchain installed on the corresponding operating system, run:

```bash
flutter pub get --enforce-lockfile
flutter build windows
flutter build linux
flutter build macos
```

Use a no-codesign build to validate iOS first:

```bash
flutter pub get --enforce-lockfile
flutter build ios --release --no-codesign
```

For Windows installer, portable package, and winget manifest maintenance, see [Windows Distribution](../distribution/windows.en.md).

## GitHub Actions and Release Versions

Repository workflows handle continuous integration, manual builds, tag releases, and distribution metadata. The release version is maintained centrally in `release.json`:

```json
{
  "version": "1.2.3",
  "build": 123
}
```

Before a release, update `release.json`, then synchronize and validate related files:

```bash
python .github/scripts/release_version.py --write
python .github/scripts/release_version.py --check --tag v1.2.3
```

`pubspec.yaml`, the release tag, and the version section in `CHANGELOG.md` must match `release.json`. `alt_store.json` is not a version source. After a stable GitHub Release succeeds, workflows update it from release assets; RC prereleases do not update the AltStore source.

The `代码分析` workflow runs version and structure checks, Python script tests, formatting checks for changed Dart files, `flutter analyze`, the full Dart test suite, and coverage reporting. `依赖安全审查` checks dependencies added or upgraded by a pull request, while `PR 平台冒烟构建` verifies Android and Windows compilation when the changed files can affect platform builds. Before starting multi-platform builds, `完整构建` reuses the same quality workflow. Manual platform builds and tag releases both reuse `.github/workflows/build.yml` so their build definitions cannot drift apart.

`完整构建` also requires a fresh RustSec scan of the exact commit and receipts from checks of the actual platform packages. Manual `mode=build` keeps verified packages in Actions. `mode=rehearsal` additionally exercises uploads and downloads using an internal draft; `rehearsal_interrupt=true` checks recovery with the original packages after an interrupted upload. Manual runs never publish a Release or advance AltStore/Winget. Tag releases publish only after all required gates pass. Security reports expire after 24 hours; recovery rescans the original lockfile. Standard packages and verification receipts are retained for 30 days. See the [release rules](release_readiness.md). Actual application packages for this project are built using GitHub Actions.

Android release workflows require these repository Secrets:

- `ANDROID_KEYSTORE`: Base64 content of the keystore file
- `ANDROID_KEY_PROPERTIES`: text content of `key.properties`

After package verification, normal and recovered releases start the shared channel workflow on `main`, wait for the website, AltStore and WinGet results, and include their links in the release summary. Retry a channel failure with `发布后渠道同步`, using the published tag. See the [channel synchronization procedure](release_readiness.md#发布后渠道同步).

AltStore reuses the fixed `automation/update-altstore` branch and its existing PR. Configure `ALTSTORE_PR_TOKEN` with permission to push a branch and create PRs, or use the existing `WINGET_PKGS_TOKEN` fallback. WinGet uses `WINGET_PKGS_TOKEN` to submit stable manifests automatically. Reports distinguish pending PRs from manifests already merged upstream.

Issue classification and format checks run by default without an AI API. `.github/scripts/issue_policy.py` validates structured reports, category-specific evidence and classification/missing-information labels. New/edit/reopen and comment changes trigger rechecks; the same bot comment is updated. Bot events, PRs, closed Issues and historical formats are skipped. Required labels are created when absent; existing label colors and descriptions are preserved. See the [reporting guide](../user/issue_reporting.en.md).

Optional AI summaries are disabled by default and run only for complete opened/edited reports. After verifying `API_URL` and `API_KEY`, set `ENABLE_AI_ISSUE_CHECK` to `true`; `ISSUE_CHECK_MODEL` can override the model. Format and AI jobs have separate per-Issue queues; skipped bot jobs cannot replace pending human checks, and slow AI calls do not block later format checks. AI updates its marked comment using the body and reporter/maintainer supplements; failure does not affect the fixed rules. Suggestions require maintainer review and never close Issues. Issue text is not interpolated into shell commands, and automation does not download attachments.

Never put Secrets, signing files, or real passwords in code, logs, or documentation examples.

## Troubleshooting

### The Build Succeeds but the App Has No Network Access

First confirm that `flutter_rust_bridge` is still `2.11.1` and that dependencies were resolved from the current repository `pubspec.lock`. Do not blindly upgrade dependencies to address initialization failures.

### `flutter_rust_bridge has not been initialized`

This usually means dependency versions have drifted. Restore the repository `pubspec.lock`, confirm the required Flutter version, and run:

```bash
flutter pub get --enforce-lockfile
```

### `Unable to satisfy pubspec.yaml using pubspec.lock`

The Flutter/Dart version or package-source environment usually does not match. Check the Flutter version required by this guide and the output of `flutter doctor -v`; do not immediately delete the lock file.

### Slow Gradle Downloads

You may temporarily use a local Gradle wrapper mirror or configure a network proxy. Environment-specific URLs must not be committed. Before submitting changes, verify that `gradle-wrapper.properties` does not contain local mirror edits.

## Historical Records and Recovery

Completed history, dependency migration, test optimization and issue snapshots remain in the [v1.18.4-rc.3 documentation tree](https://github.com/CyrilPeng/Venera-Next/tree/v1.18.4-rc.3/doc). Restore the corresponding tag or saved Git bundle in an independent workspace, checking source, locks and version. Historical SHAs and published assets still identify their original inputs. See [HarmonyOS recovery tags](harmonyos_releases.en.md#historical-sources-and-recovery).

Put temporary command/analysis logs in `logs/` and generated projects, SDKs, downloaded installers and compiler caches in ignored `build/`. After acceptance, retain source, final outcomes, important failures, security and device evidence, then remove reproducible copies. Merge durable rules into maintained guides rather than adding a plan/follow-up document each release.
