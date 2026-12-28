# Ravi's own build

This branch is `main` plus this folder. It never goes into a pull request: the source is upstream's, and the
name, bundle id, version label and signature are set on the finished app by `rebuild.sh`.

## After a change

Every change gets its own branch from `main`. Commit it there, then:

```sh
git switch ravi-build && git merge my-change && ravi/rebuild.sh
```

That builds and signs on the Forge, then installs and starts the app here. It never replaces the app while it
is recording: it stops, and `ravi/rebuild.sh install` finishes the job later. After a reinstall the screen has
to be picked again. The tests: `ravi/rebuild.sh test`.

To take in what is new in the original project:

```sh
git switch main && git pull --ff-only upstream main && git push && git switch ravi-build && git merge main && ravi/rebuild.sh
```

## What differs from the official app

- It is called Capture, in `/Applications/Capture.app`. Recordings keep their old folder and name:
  `~/Movies/BetterCapture/BetterCapture_YYYY-MM-DD-HH.mm.ss.mov`.
- Bundle id `com.raviautar.BetterCapture`. macOS ties the Screen
  Recording and Microphone permission to id plus signature, so an own id gives this build its own permission
  and settings, and it never fights with an official copy.
- The signature's requirement names the team, not the certificate, so a rebuild or a renewed certificate keeps
  the permissions. The certificate is the "Apple Development" one in the Forge's login keychain.
- No updates: the feed address is taken out and the updater never starts without the project's key.
- Settings are in the `com.raviautar.BetterCapture` defaults domain.
