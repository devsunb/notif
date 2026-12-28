#!/usr/bin/env bash
# Builds, notarizes and publishes a release, and updates the Homebrew tap.
# Usage: ./scripts/release.sh <version, e.g. 0.1.0>
# NOTIF_RELEASE_PUBLISH=0 stops before publishing; NOTIF_RELEASE_NOTARIZE=0 skips notarization.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

version="${1:?usage: scripts/release.sh <version, e.g. 0.1.0>}"
identity="${NOTIF_RELEASE_IDENTITY:-Developer ID Application}"
profile="${NOTIF_PROVISIONING_PROFILE:-$HOME/.config/notif/notif.provisionprofile}"
notary="${NOTIF_NOTARY_PROFILE:-devsunb}"
tap="${NOTIF_TAP_DIR:-$(cd .. && pwd)/homebrew-tap}"
publish="${NOTIF_RELEASE_PUBLISH:-1}"
notarize="${NOTIF_RELEASE_NOTARIZE:-1}"
tag="v$version"
out="$PWD/build/release"
app="$out/Notif.app"
zip="$out/Notif-$version.zip"
tapcask="$tap/Casks/notif.rb"

fail() { echo "release: $1" >&2; exit 1; }
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "the version must look like 0.1.0"
[ -f "$profile" ] || fail "no provisioning profile at $profile"
if [ "$publish" = 1 ]; then
    [ "$notarize" = 1 ] || fail "a published release must be notarized"
    [ -z "$(git status --porcelain)" ] || fail "there are uncommitted changes"
    git fetch -q origin
    [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "HEAD is not origin/main"
    ! git rev-parse -q --verify "refs/tags/$tag" > /dev/null || fail "the tag $tag already exists"
    [ -z "$(git -C "$tap" status --porcelain)" ] || fail "the tap has uncommitted changes: $tap"
    git -C "$tap" fetch -q origin
    git -C "$tap" merge-base --is-ancestor origin/main HEAD || fail "the tap is behind origin/main"
fi

swift test
mkdir -p "$out/Casks"
UNIVERSAL=1 VERSION="$version" SIGN_IDENTITY="$identity" PROVISIONING_PROFILE="$profile" \
    OUTPUT_DIR="$out" ./scripts/build-bundle.sh

codesign --verify --strict "$app"
entitlements="$(codesign -d --entitlements - --xml "$app" 2> /dev/null)"
[[ "$entitlements" == *usernotifications.communication* ]] \
    || fail "the app lacks the Communication Notifications entitlement"
[ "$(lipo -archs "$app/Contents/MacOS/notif")" = "x86_64 arm64" ] || fail "the build is not universal"
# An entitlement the profile doesn't grant shows only when the app is launched
ln -sf "$app/Contents/MacOS/notif" "$out/notif"
for command in "$app/Contents/MacOS/notif" "$out/notif"; do
    [ "$("$command" --version)" = "$version" ] || fail "$command does not run as $version"
done

if [ "$notarize" = 1 ]; then
    ditto -c -k --keepParent "$app" "$zip"
    xcrun notarytool submit "$zip" --keychain-profile "$notary" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
fi
ditto -c -k --keepParent "$app" "$zip"

sha="$(shasum -a 256 "$zip" | cut -d ' ' -f 1)"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")"
macos="$(brew ruby -e 'puts MacOSVersion.new(ARGV[0].to_i.to_s).to_sym' "$minimum")"
sed -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sha/" -e "s/@MACOS@/$macos/" \
    scripts/cask.rb.in > "$out/Casks/notif.rb"
brew style "$out/Casks/notif.rb"
echo "release: $zip sha256=$sha"
[ "$publish" = 1 ] || { echo "release: stopped before publishing; see $out"; exit 0; }

git tag -s "$tag" -m "Notif $version"
git push origin "$tag"
gh release create "$tag" "$zip" --repo devsunb/notif --title "Notif $version" --generate-notes
mkdir -p "$tap/Casks"
cp "$out/Casks/notif.rb" "$tapcask"
git -C "$tap" add Casks/notif.rb
git -C "$tap" commit -m "notif $version"
git -C "$tap" push origin HEAD
