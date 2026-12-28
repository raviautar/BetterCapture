#!/bin/zsh
# Ravi's own build: builds the checked-out commit on the Forge, signs it there, installs it on this laptop.
#   ravi/rebuild.sh           build, sign, install, start
#   ravi/rebuild.sh test      run the project's test suite on the Forge
#   ravi/rebuild.sh install   install the last build again (for when a recording was running)
# Only committed work is built. Nothing is compiled on the laptop.
set -euo pipefail
cd "${0:A:h}/.."

HOST=forge-m1
NAME=Capture                                      # the name people see; files and folder stay BetterCapture
APP=/Applications/$NAME.app
ID=com.raviautar.BetterCapture
TEAM=86FRV94J43
BUILT=build/$NAME.tgz                             # ignored by git, packed so macOS never sees a second app
DIR=workspace/.build-bettercapture                # on the Forge, removed at the end
XCODE="DEVELOPER_DIR=/Applications/Xcode.app xcodebuild -project BetterCapture.xcodeproj -scheme BetterCapture -derivedDataPath ../dd -disablePackageRepositoryCache"
die(){ print -ru2 -- "$*"; exit 1; }

# Leaves nothing on the Forge. The tests also leave settings files and a command-line link behind.
clean_forge(){
  ssh $HOST "rm -rf $DIR; cd ~/Library/Preferences && find . -maxdepth 1 \\( -name 'com.sattlerjoshua.BetterCaptureTests.*.plist' -o -name 'com.sattlerjoshua.BetterCapture.debug.plist' \\) -delete
    case \"\$(readlink ~/.local/bin/bettercapture)\" in *$DIR/*) rm ~/.local/bin/bettercapture ;; esac"
}

send_source(){
  [[ -z "$(git status --porcelain)" ]] || print "note: uncommitted changes are not in this build"
  git archive HEAD | ssh $HOST "rm -rf $DIR && mkdir -p $DIR/src && tar -x -C $DIR/src"
}

run_tests(){
  send_source
  ssh $HOST "cd $DIR/src && $XCODE test -destination platform=macOS CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO > ../log 2>&1; rc=\$?; grep -E 'error:|✘|Test run with|TEST (SUCCEEDED|FAILED)' ../log; exit \$rc"
}

build(){
  local version sha count
  version="$(git describe --tags --match 'v2*' --abbrev=0)-fork"; version="${version#v}"
  sha=$(git rev-parse --short HEAD); count=$(git rev-list --count HEAD)
  send_source
  print "building $version ($sha) on $HOST"
  ssh $HOST "cd $DIR/src && $XCODE build -configuration Release -destination generic/platform=macOS ARCHS=arm64 CODE_SIGNING_ALLOWED=NO ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO > ../log 2>&1 || { grep -E 'error:|FAILED' ../log; exit 1; }"

  # An SSH login cannot use the signing key, a one-off launchd job in the desktop session can.
  ssh $HOST "cat > $DIR/sign.sh" <<SIGN
cd "\$HOME/$DIR"; exec > sign.log 2>&1
sign(){ codesign --force --timestamp --options runtime --sign "Apple Development" "\$@" || { echo 1 > rc; exit 1; }; }
mv dd/Build/Products/Release/BetterCapture.app $NAME.app || { echo 1 > rc; exit 1; }
app=$NAME.app; mv \$app/Contents/MacOS/BetterCapture \$app/Contents/MacOS/$NAME
plist=\$app/Contents/Info.plist; pb=/usr/libexec/PlistBuddy
\$pb -c "Set :CFBundleIdentifier $ID" -c "Set :CFBundleDisplayName $NAME" \
  -c "Set :CFBundleName $NAME" -c "Set :CFBundleExecutable $NAME" \
  -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $count" -c "Add :GitSHA string $sha" \
  -c "Delete :SUFeedURL" -c "Add :SUEnableAutomaticChecks bool false" "\$plist" || { echo 1 > rc; exit 1; }
# The name in the permission dialogs and in the app's own texts, in every language. Keys stay as they are.
for texts in "\$plist" \$app/Contents/Resources/*.lproj/*.strings; do
  plutil -convert xml1 "\$texts"
  case "\$texts" in
    *Info.plist) sed -i '' '/needs access to/s/BetterCapture/$NAME/g' "\$texts" ;;
    *) sed -i '' '/<key>/!s/BetterCapture/$NAME/g' "\$texts"; plutil -convert binary1 "\$texts" ;;
  esac
done
sparkle=\$app/Contents/Frameworks/Sparkle.framework
for part in \$sparkle/Versions/B/XPCServices/*.xpc; do sign --preserve-metadata=entitlements "\$part"; done
sign \$sparkle/Versions/B/Autoupdate; sign \$sparkle/Versions/B/Updater.app; sign \$sparkle
sign \$app/Contents/Helpers/bettercapture
# The requirement names the team, not the certificate, so a renewed certificate keeps the permissions.
sign --entitlements src/BetterCapture/BetterCapture.entitlements \
  -r='designated => identifier "$ID" and anchor apple generic and certificate leaf[subject.OU] = "$TEAM"' \$app
codesign --verify --strict --deep \$app; echo \$? > rc
SIGN
  ssh $HOST "cd $DIR && cat > sign.plist <<XML
<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict><key>Label</key><string>ravi.bettercapture-sign</string>
<key>ProgramArguments</key><array><string>/bin/zsh</string><string>\$PWD/sign.sh</string></array>
<key>RunAtLoad</key><true/></dict></plist>
XML
launchctl bootstrap gui/\$UID sign.plist; for i in {1..120}; do [ -s rc ] && break; sleep 1; done
launchctl bootout gui/\$UID/ravi.bettercapture-sign 2>/dev/null
[ \"\$(cat rc 2>/dev/null)\" = 0 ] || { echo 'signing failed (no answer: look for a dialog on the Forge)'; cat sign.log; exit 1; }"

  mkdir -p build
  ssh $HOST "tar -cz -C $DIR $NAME.app" > $BUILT
}

install_app(){
  [[ -s $BUILT ]] || die "nothing built yet"
  local new pid
  new=$(mktemp -d); tar -xz -C "$new" -f $BUILT
  codesign --verify --strict --deep "$new/$NAME.app" || die "the build did not arrive intact"
  pid=$(pgrep -f "^$APP/Contents/MacOS/$NAME" || true)
  if [[ -n "$pid" ]]; then
    lsof -p $pid | grep -qE ' [0-9]+[uw] +REG .*\.(mov|mp4)$' &&
      die "a recording is running, nothing was replaced. When it is done: ravi/rebuild.sh install"
    kill $pid; while kill -0 $pid 2>/dev/null; do sleep 0.2; done
  fi
  rm -rf "$APP"; mv "$new/$NAME.app" "$APP"; rmdir "$new"
  open -g "$APP"
  print "installed $NAME $(defaults read "$APP/Contents/Info" CFBundleShortVersionString) ($(defaults read "$APP/Contents/Info" GitSHA)). Pick the screen again in the menu bar."
}

# At the top level: in zsh a trap set inside a function runs when that function ends.
case "${1:-}" in ""|build|test) trap clean_forge EXIT ;; esac
case "${1:-}" in
  "") build; install_app ;;
  build) build ;;
  test) run_tests ;;
  install) install_app ;;
  *) die "usage: ravi/rebuild.sh [build|test|install]" ;;
esac
