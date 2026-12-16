# rabadiyaronak/WinRust: fork notes

This fork of [Lemxy/WinRust](https://github.com/Lemxy/WinRust) builds a **hardened** WinRust. Its signed updates come from **this repository only**. Everything fork-specific is a build setting, so the diff against upstream stays small and upstream syncs stay easy.

## Branches and remotes

| Name | What |
|---|---|
| `origin` | `github.com/rabadiyaronak/WinRust` (this fork) |
| `upstream` | `github.com/Lemxy/WinRust`. Fetch only: pushing is disabled (`git remote set-url --push upstream DISABLED`) |
| `main` | exact mirror of `upstream/main`. Never commit here |
| `custom` | default branch: upstream plus the fork's changes |
| `feat/*` | one branch per change, merged into `custom` by pull request |

Local, uncommitted git settings used by `scripts\publish.ps1` and `scripts\release.ps1`:
```
git config winrust.repo rabadiyaronak/WinRust
git config winrust.branch custom
```

### Syncing with upstream
```powershell
gh repo sync rabadiyaronak/WinRust --source Lemxy/WinRust   # main <- upstream (fast-forward)
git fetch upstream
git switch custom
git merge upstream/main                                     # resolve conflicts, if any, in the fork's small diff
powershell -ExecutionPolicy Bypass -File scripts\build-all.ps1
cargo test --workspace; Push-Location plugins\rust-search; cargo test; Pop-Location
```
Then publish a release (below). After an upstream version bump, start `fork_rev` again at 1, e.g. `v0.8.4.1`.

## Build settings (`.cargo/config.toml` `[env]`)

`common/src/lib.rs` (`build_cfg`) reads these with `option_env!`. With none set, every program behaves exactly as upstream.

| Variable | Fork value | Effect |
|---|---|---|
| `WINRUST_REPO` | `rabadiyaronak/WinRust` | releases the auto-updater and the "update available" link use |
| `WINRUST_UPDATE_KEY` | `dcb4239a…3f3c46` | ed25519 public key that update manifests must be signed with |
| `WINRUST_AUTOUPDATE` | `"1"` | SYSTEM task `WinRust-update` (at boot and daily). `"0"` builds without it |
| `WINRUST_HARDENED` | `"1"` | see below |
| `WINRUST_MODS_REPO` | *(unset: upstream)* | where the mod store reads `mods/` |
| `WINRUST_FORK_REV` | *(set by CI)* | fourth version part: `v0.8.3` + `1` = `v0.8.3.1` |

`update-key.pub` is still **upstream's** key. It checks the upstream mod store's moderator list, not updates.

### What `WINRUST_HARDENED=1` changes
- **purge** (irreversible app removal) is not embedded or offered. A copy left by an earlier install is removed on rollback.
- **Defender:** build-cache and game-library *path* exclusions stay; no *process* exclusions for `cargo.exe` or `rustc.exe`.
- **VBS / memory integrity off** can't be applied (`--undo` and uninstall still revert an earlier change).
- **Mod store:** a mod no moderator checked is refused if it asks for `keyboard`, or for `clipboard` together with `net`, or if it has `startup` lines.

`plugin-launcher version` (admin shell) prints the version, releases URL, update key, and the auto-update and hardened settings of any build.

## Signing key and releases

- The private key is a 64-hex Ed25519 seed. It exists **only** as the secret `WINRUST_SIGNING_KEY_HEX` in the GitHub environment `release`, plus the owner's offline backup. It never goes into the repo or chat.
- The `release` environment needs the owner's approval to run, and only the `custom` branch can deploy.

### Publishing a release
GitHub → Actions → **release** → *Run workflow* on `custom`, `fork_rev` = `1`, `2`, … → approve the `publish` job.
- `build` job: builds the hardened installer with the fork version and runs the tests. It has a read-only token and no secret.
- `publish` job: runs no cargo or crate code. `scripts\ci-release.ps1` writes `manifest.txt`, then refuses unless:
  - the exe contains `WINRUST_UPDATE_KEY`
  - the secret's public key equals it
  - the signature verifies.

  It signs with the runner's OpenSSL, attests build provenance, and publishes `WinRust.exe`, `manifest.txt` and `manifest.sig` as `v<version>.<fork_rev>`.

Check a downloaded release:
```powershell
gh attestation verify WinRust.exe --repo rabadiyaronak/WinRust
target\release\winrust-sign.exe verify manifest.txt manifest.sig dcb4239a013621334fe6873debf237e0292027af1a7d9d95fbf3aa69753f3c46
```

### Rotating or replacing the key
1. Generate a new key: `cargo run --release -p winrust-sign -- keygen <pub out>` (with `WINRUST_SIGNING_KEY` pointing at a new path).
2. Replace the secret, update `WINRUST_UPDATE_KEY`, and publish a release.

**Installed copies only trust the key they were built with.** A copy built with the old key must be updated with a release signed by the old key, made before you switch, or reinstalled by hand.

## CI (`.github/workflows/build.yml`)
- Least-privilege token, and every action pinned to a commit SHA.
- Jobs:
  - build and tests
  - `cargo deny` (advisories, bans, sources; `deny.toml`) for both lockfiles
  - clippy (reports only).
- Dependabot sends weekly PRs to `custom`.

## Installing on a PC
1. Create a System Restore point.
2. Download `WinRust.exe` from **this fork's** latest release, never from upstream.
3. Run it as administrator: first **Try for 15 minutes**, then **Express**.
4. To remove it: **Remove WinRust** in the installer, or Settings → Installed apps → WinRust → Uninstall. If the taskbar is gone: Ctrl+Alt+Del → Task Manager → `explorer.exe`.
5. To turn off updates on one PC: `plugin-launcher autoupdate off`.
