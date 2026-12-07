# Releasing

The Git tag sets the version. Tags are named `vX.Y.Z`, following [Semantic Versioning](https://semver.org/). The AWS and Azure modules share one version.

The launcher version follows the module version: `LAUNCHER_VERSION` in [aws/lambda_function.py](aws/lambda_function.py) and `launcher_version` in [azure/main.tf](azure/main.tf) always equal the version of the top section of [CHANGELOG.md](CHANGELOG.md). Scalr shows the launcher version on the agent pool and warns about older launchers. The [tests](tests/test_lambda_function.py) fail when one of them differs.

A release has three parts: a section in [CHANGELOG.md](CHANGELOG.md), the tag, and a GitHub release. No workflow runs on the tag, so you create the GitHub release yourself.

## Choose the version

- **Major:** users must act before they apply, for example a removed variable or a higher provider minimum.
- **Minor:** a new feature that applies without changes.
- **Patch:** a fix.

Before 1.0.0, a breaking change bumps the minor version, and everything else bumps the patch version.

## Changelog format

The top section of the changelog is the next release. Its heading names the version and is marked `(Unreleased)`:

```markdown
## [X.Y.Z](https://github.com/Scalr/terraform-scalr-serverless/tree/vX.Y.Z) (Unreleased)
```

- Add entries to the top section. If its tag exists, start a section for the next version above it.
- When you start a section, set the launcher version to the same `X.Y.Z`.
- If a later change makes the release breaking, raise the version in the heading and the launcher version in the same pull request.
- End each section, except the first release, with a compare link: `[Full Changelog](https://github.com/Scalr/terraform-scalr-serverless/compare/v<previous>...vX.Y.Z)`.

## Release steps

1. Merge the changes of the release into `main`, with their changelog entries under `(Unreleased)`.
2. Open a pull request that replaces `Unreleased` with today's date, `YYYY-MM-DD`. Check that the heading, the compare link, and the launcher version match the release version. Run `just lint`, `just validate`, and `just test`.
3. After the pull request merges, tag its merge commit on `main` and push the tag:

   ```shell
   git tag -a vX.Y.Z -m "vX.Y.Z" <merge-commit>
   git push origin vX.Y.Z
   ```

4. Create the GitHub release from the tag, with the changelog section as its notes:

   ```shell
   gh release create vX.Y.Z --title vX.Y.Z --notes-file {notes_file}
   ```

   `{notes_file}` holds the entries of the `X.Y.Z` section, without its heading.

Never move or delete a pushed tag. To fix a release, publish a new patch version.
