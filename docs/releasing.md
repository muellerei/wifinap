# Releasing

Notes for the maintainer.

1. Set `CFBundleShortVersionString` in `Support/Info.plist` to the new version.
2. Add a `## [X] - <date>` section to `CHANGELOG.md`. Its text becomes the release notes. A test keeps the plist and the newest changelog section equal.
3. Merge to `main` and wait for CI to pass.
4. Create the tag `vX` on the merged commit and push it to `origin`.
5. The `release` workflow checks that the tag equals the plist version, builds a source archive with `git archive`, and creates the GitHub release with the archive as its asset. A version with a hyphen (`0.1.0-beta.2`) is marked as a pre-release. The SHA-256 of the archive is the last line of the release notes.
6. In the tap `muellerei/homebrew-tap`, open a pull request that sets the formula `url` to `https://github.com/muellerei/wifinap/releases/download/vX/wifinap-X.tar.gz` and `sha256` to the hash from the release notes.

## Why our own archive

The formula pins a SHA-256. GitHub's automatic archives for a tag do not promise a fixed hash, so a hash taken from one can stop matching later. The archive attached to the release is created once and stays as it is.

The release notes can be checked without a tag: `scripts/release-notes.sh X` prints the section for version `X`.
