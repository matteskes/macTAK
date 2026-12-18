# Contributing to macTAK

macTAK ports the TAK geospatial stack (the takkernel engine + commoncommo
comms) to native macOS — see [README.md](README.md) for what that means and
where the port stands. Work is organized as gates (G0–G6) containing
milestones (M-numbers), per [docs/roadmap.md](docs/roadmap.md); a milestone
isn't done until its exit criteria run as `make` targets and pass. This guide
covers setup, where changes land, the CI contract, and the house style that
keeps this repo's documentation honest.

## Reading order

Read these before the first PR — each one is short and everything later
assumes them:

| Doc | Why |
|---|---|
| [README.md](README.md) | What macTAK is, feature status mapped to gate criteria, repo layout |
| [docs/feasibility-report.md](docs/feasibility-report.md) | The measured numbers behind the port strategy |
| [docs/architecture.md](docs/architecture.md) | Verified upstream layout, LOC inventory, dependency graph |
| [docs/pathway-c.md](docs/pathway-c.md) | Host strategy (JVM vs native Swift), renderer mapping, risk register |
| [docs/roadmap.md](docs/roadmap.md) | The gate-gated plan with exit criteria and fallback decision points |
| [docs/ci-qa.md](docs/ci-qa.md) | CI tiers, runner strategy, as-landed state |
| [docs/atak-feature-coverage.md](docs/atak-feature-coverage.md) | ATAK's feature set mapped to what macTAK supports today |
| [docs/rebase-study-5.5.md](docs/rebase-study-5.5.md) | Measured cost of moving the upstream baseline from 4.6 to 5.5 |
| [dev/spike/g55/NOTES.md](dev/spike/g55/NOTES.md) | How the baseline moved from 4.6 to 5.5: the patch port, each step, traps, and where every piece now lives |
| [dev/g1/NOTES.md](dev/g1/NOTES.md) · [dev/g2/NOTES.md](dev/g2/NOTES.md) | Engineering notes: how each milestone actually went — traps, gate logs, guards |

## Setup

macOS arm64; Homebrew for the native dependency sets:

```bash
brew bundle install              # Brewfile = the union of every workflow's brew installs
make hooks                       # install the pre-commit gate (core.hooksPath .githooks)
```

- **The Homebrew versions are pinned** in `Brewfile.lock.json` (#151). Each
  build checks the formulas it uses against it first
  (`dev/deps/brew-pins.py`) and stops when one differs; see "Moving a
  Homebrew pin" below.

- **No library the app ships comes from Homebrew** (issue #386).
  `dev/g1/build-native.sh` builds them first from the upstream source
  pinned in `dev/deps/deps.lock` (`make deps`): GDAL, PROJ, OpenSSL,
  protobuf and the rest, with only the GDAL drivers macTAK allows, and a
  bundle that ships a Homebrew library fails
  (`dev/deps/check-provenance.py`). Homebrew supplies build and test tools
  only; its `gdal` stays installed for the test controls and fixture
  scripts (`ogrinfo`, `gdal_translate`). See `dev/deps/README.md`.
- **JDK 21 (arm64)** for all JVM work: every JVM macTAK starts (canaries,
  `atak-headless`, the render harness, `jni-tests`, the shell's in-process
  `JNI_CreateJavaVM`), the `javac` for macTAK's own Java (`--release 21`)
  and the takkernel Gradle build (8.13). `brew install --cask zulu@21`;
  any JDK 21 arm64 works. `dev/jdk.sh` finds it and checks its version;
  `MACTAK_JDK21_HOME` picks a specific one. The app itself doesn't use
  it: `make app` bundles the runtime from `make jdk-runtime`, and
  `MACTAK_JAVA_HOME` points a built app at another JDK 21 for testing.
- **The Java runtime the app will ship** (#388) is OpenJDK built from the
  pin in `dev/deps/deps.lock` by `make jdk-runtime`
  (`dev/jdk/build-runtime.sh`), trimmed with jlink. It builds with the
  JDK 21 above, Homebrew's `autoconf` and Xcode's Metal Toolchain
  (`xcodebuild -downloadComponent MetalToolchain`), in about 2 minutes
  on an 18-core Mac.
- **`src/` is populated by you, never committed** (gitignored): the
  read-only upstream pin is `TAK-Product-Center/atak-civ` @
  `9f6893dd657feacc35ec5de03dad721c2e44170e` (5.5.1.10), a sparse checkout
  plus one Git LFS file — the same paths CI's engine jobs check out:

  ```bash
  git clone --filter=blob:none --no-checkout https://github.com/TAK-Product-Center/atak-civ src
  git -C src sparse-checkout set takkernel commoncommo takcot takproto khronos \
      takengine/thirdparty/tinygltfloader depends
  GIT_LFS_SKIP_SMUDGE=1 git -C src checkout 9f6893dd657feacc35ec5de03dad721c2e44170e
  git -C src lfs pull --include=depends/tinygltf-2.4.1-mod.tar.gz
  ```

  CI's ref and this pin are kept in sync (`ci.yml`, `cot-roundtrip.yml`).
  The 4.6 baseline (`deptofdefense/AndroidTacticalAssaultKit-CIV` @
  `889eee2`) ended at the re-pin; `dev/spike/g55/NOTES.md` records the move.

First build is the long one (~470 translation units): `make build` (kernel
jars from `src/`, engine, comms), then `make angle` (stages the SHA256-pinned
ANGLE pair, writes `PROVENANCE.txt`, runs the pbuffer smoke) and
`make build-angle` (rebuilds with `MACTAK_GLES=angle`). That Electron pair
runs the render tests, but `app/bundle.sh` ships only ANGLE built from
source: run `make angle-from-source` once before the first bundle.

## The gate ladder

Every milestone lands through `make` targets that fail loudly on the ways a
test can lie: sentinel pixels in readbacks, a 0-byte artifact, stale
post-teardown GL errors, a frame count that lies about elapsed time. If a
gate passes, the artifact was really produced this run.

| Target | What it proves | Runs where |
|---|---|---|
| `make build` | the kernel jars build from `src/`; engine + comms compile and link; the engine C++ tests, JNI tests and load canaries pass | CI + local |
| `make test-kernel` | takkernel's own `:port` and `:shared` unit tests on Gradle 8.13, minus what needs the TAK artifactory (`dev/g1/kernel/kernel-tests.gradle`) | CI (JVM job) + local |
| `make test-roundtrip` | CoT in/out, hermetically: two headless clients vs `dev/g1/headless/fake-cot-server.py` (no external TAK server) | CI (on `dev/g1/**` changes) + local |
| `make test-jni` | the wave-5/6 JNI guards and the Java-backed `IOProviderFactory` proxy on a real desktop JVM: guards 7 pins (neutral bailouts, clean `JNI_OnLoad` failure) + kernel 6 pins (real files through the proxy) | CI (native job) + local; skips (exit 0) when no JDK 21 is installed |
| `make test-tls-floor` | commo's crypto floor (ADR 0001): a TLS 1.1-only server is refused, and a TLS 1.3 server offering any single group connects — the hybrid post-quantum X25519MLKEM768 and SecP384r1MLKEM1024, X25519, P-256, P-384 and ffdhe2048. TLS 1.2 connects with forward-secret AEAD suites (ECDHE-GCM, ECDHE-ChaCha20, DHE-GCM); a static RSA or CBC-SHA1 server is refused, with a log naming the legacy TLS compatibility switch, and connects with it on (`--legacy-tls`), which the log says; TLS 1.3 connects either way | CI (CoT round-trip job) + local; needs the staged engine and commo, and Homebrew's openssl@3 |
| `make test-quic` | commo streams over QUIC (ngtcp2's `ossl` backend) to a hash-pinned aioquic stand-in, refuses a clientAuth-only impostor certificate, and logs a failed handshake's cause (`ECONNREFUSED` from a closed port) | CI (comms job) + local |
| `make test-gdal-network` | opening a hostile layer file (an OGR VRT or GML that names a URL) makes no network request: stock `ogrinfo` fetches as the control, the engine's import path must not | CI (native-engine job) and local; needs an engine build |
| `make test-commo-https` | commo's https path (enrollment) against loopback servers: a matching CA connects; another CA, a wrong host name and a client-only certificate are refused without a crash; no CA accepts anything; a TLS 1.2 server with only static RSA is refused unless the enrollment has legacy TLS compatibility on, which commo logs | CI (comms job) and local; needs `dev/g1/build-commo.sh`'s commo |
| `make test-render` | a GeoJSON layer over MBTiles renders through the engine into an EGL pbuffer, zero GL errors, every `asset:` icon resolved, PNG artifact; a GeoTIFF draws through GDAL with the right colour over known ground points; GeoTIFF and DTED elevation read back the right heights and draw as terrain; the gesture canary lands every Apple Maps gesture where it belongs on screen | CI + local |
| `make test-render-resize` / `test-render-window` | the window surface survives mid-run `drawableSize` changes | CI + local |
| `make check-gen-gles-shim` | committed GLES shim matches its generator's output | CI + local |
| `make build-shell` | the Swift/C shell compiles | CI + local |
| `make docs-site` | the docs site builds in MkDocs strict mode: every link and anchor between the documents resolves | CI (`docs-site.yml`) + local |
| `make exit-run` | G2's exit run: real imagery, vector and terrain in the shell's window under a 10 s gesture tour; zero dropped frames, no GL error (through ANGLE's debug output); fps, GPU time, GC pauses, memory and cold start reported | **dev Mac only** — a GUI session, and the network once to fetch the real data |
| `make test-app` | the Swift package at `app/` builds every product against `dev/g1/build-commo.sh`'s commo, and `swift test` passes: two `CommoClient`s see each other over TCP, mutual TLS and QUIC, and a client from another CA is refused; data packages import into a throwaway keychain, never the login keychain; clients enroll for certificates against a fake enrollment server; a server below the crypto floor (static RSA, CBC-SHA1) is refused on the streaming connection, enrollment, the device profile and the shim's HTTPS GET unless its legacy TLS compatibility is on, and a server saved before that setting existed loads with it on (`LegacyTlsTests`, G1.36); mesh peers with one key see each other, while a plain peer or one with another key hears nothing, and 5.5's 64-character key rule splits the key (`MeshTests`, `MeshKeyTests`, G5 #310); 5.5's `PreferenceControl.loadSettings` stores each preference class, adds `cot_streams` as servers and hands the mesh key to the Keychain, and `ImportPrefResolver` loads an imported `.pref` as Allow/Prompt/Deny says and scrubs its secrets (`PreferenceControlTests`, `PreferenceServerTests`) (`make test-app-comms` is an alias) | CI (shell job, on the comms job's commo) and local; needs a built commo, its patched headers and its curl (`dev/g1/build-commo.sh`), and Homebrew's openssl@3 |
| `make app` | builds `build/MacTAK.app`, the SwiftUI app around the map; open it to check by hand | **dev Mac only**: the bundle carries this Mac's engine build |
| `make smoke-window` / `make test-shell` | a real window opens and presents frames; `test-shell`'s live leg keeps it rendering through a scripted pan and resize (Retina, frame times logged), and its gestures leg drives the camera with real input events through AppKit | **dev Mac only** — needs a GUI session; CI runners have no WindowServer, so CI compiles the shell but the last mile of every window milestone is a local gate |

Run the affected gates before pushing; CI will re-run the ones it can.

## Non-negotiables

- **License:** the repo inherits GPL-3.0 from upstream ATAK-CIV
  (`TAK-Product-Center/atak-civ`, formerly
  `deptofdefense/AndroidTacticalAssaultKit-CIV`); contributions are licensed
  GPL-3.0. macTAK is an independent open-source project — not an official TAK
  product and not affiliated with the US Government.
- **`src/` is read-only, always.** Engine changes are exported as patch files
  under `dev/g1/patches/` (applied with `patch -p3` into the engine work tree
  by the build scripts) — never edited in place, never committed there.
- **GOTS artifacts never enter the repo.** WinTAK-derived captures and any
  government-off-the-shelf material stay gitignored (e.g. under
  `dev/reference/`).
- **Binaries carry proof.** Jars are committed only under `transplants/` with
  a `SHA256SUMS` manifest that lists every jar; `dev/check-transplants.sh`
  verifies them (pre-commit hook, `make check-transplants`, and CI's lint
  job on every PR), and an unlisted jar fails it. The takkernel jars are
  not committed: CI and `make build` build them from the pinned `src/`.
  External downloads are SHA256-pinned: ANGLE (`dev/g2/fetch-angle.sh`,
  which writes `PROVENANCE.txt`), ngtcp2 (`dev/g1/fetch-ngtcp2.sh`) and
  aioquic with its dependencies (`--require-hashes`,
  `dev/g1/headless/test/requirements-quic.txt`), and MkDocs for the docs
  site (`--require-hashes`, `dev/docs-site/requirements-docs.txt`).
- **The shipped license set is inventoried.** `licenses/inventory.csv` is
  the single list of every third-party component the app bundle carries —
  the Brewfile's runtime formulas, the pinned-tarball builds, commo's
  statically linked libraries, ANGLE, every engine jar — each with its
  SPDX terms and its license text under `licenses/texts/`. Adding or
  renaming any of those without an inventory row fails
  `dev/deps/check-licenses.py`: CI's license gate (`supply-chain.yml`) on
  every PR, and `--bundle` inside every `app/bundle.sh` run against what
  was actually staged. After editing the inventory, regenerate and commit
  the notices:
  `python3 -I dev/deps/stage-licenses.py --notices THIRD-PARTY-NOTICES.md`.
  The full audit, findings and elections (which license option of a
  tri-licensed library macTAK takes) live in
  [docs/license-audit.md](docs/license-audit.md).

## Where changes land

| You're changing | It goes in | Enforced by |
|---|---|---|
| Engine C++ behavior | `dev/g1/patches/*.patch` — one focused patch per fix, with the why in comments at the patch site | patches are the only path; `build-native.sh` applies them at `--fuzz=0` and fails on any hunk that does not |
| Engine Java classes (render path) | a Java hunk in `dev/g1/patches/*.patch`, nothing else: `dev/g2/render/env.sh` regenerates the shadowed class from `src/` + the hunk on each compile | the hunk must apply at `--fuzz=0` or the render build fails; there is no committed copy to drift |
| A newer upstream baseline | the record `dev/spike/g55/NOTES.md` describes; `dev/spike/g55/refresh-patches.py` sorts `dev/g1/patches` against the new tree | the full gate ladder on the new tree |
| The GLES shim (`android.opengl.GLES20/30` + JNI forwarder) | the generator `dev/g2/gen-gles-shim.py`, then `make gen-gles-shim` and commit the output | `check-gen-gles-shim` fails on hand-edited output ("a miss is loud, not silent") |
| The Swift app and the G2 harness (G3) | `app/` (a Swift package: `CJavaBoot`, `MacTAKCore`, `mactak-shell`, `MacTAK`, `CCommoShim` and `MacTAKComms`); the Java side Swift calls is `dev/g2/render/src/mactak/engine/` | `make test-app` (CI): every product builds, drift tests keep the JNI boundary in step, and the comms legs run over TCP, mutual TLS and QUIC |
| Render harness and headless tools | `dev/g2/shell/` (scripts and gates), `dev/g2/render/`, `dev/g1/headless/` | `shellcheck -x` + `bash -n` via hook and `make lint` |
| A third-party component (jar, Homebrew formula, tarball build) | `licenses/inventory.csv` + `licenses/texts/`, then regenerate `THIRD-PARTY-NOTICES.md` (`dev/deps/stage-licenses.py --notices`) | `dev/deps/check-licenses.py` — CI's license gate (`supply-chain.yml`) and every `app/bundle.sh` run (`--bundle`) |
| Docs | the doc itself + `CHANGELOG.md` under **Unreleased** | `docs.yml` (markdownlint + link check) |

## Branches, commits, pull requests

- **Branches** `<area>/<kebab-topic>` — e.g. `g2/m32-shell`,
  `g1/wave5-jni-bridge-hygiene`, `docs/release-0.3.1`, `chore/lint-exclude-src`.
- **Commit subjects** `<area>: <topic> — <summary>` (imperative), areas
  matching top-level layout — e.g. `g2: m3.2 — the Swift/AppKit shell boots
  the JVM and hosts the window`, `docs: cut 0.3.1 — window surfaces (M3.0–M3.1)`.
- **PRs target `main`.** Merges are merge commits (history keeps PR shape),
  and the branch is deleted after merge.
- **CHANGELOG.md** accumulates under **Unreleased** per PR — Keep a Changelog
  1.1.0 format, entries citing trap numbers and patch filenames. Versions
  bump at gate completions (0.1.0 G0 → 0.2.0 G1 → 0.3.0 G2, patch releases
  for hardening waves) and release cuts happen in a follow-up `docs:` PR that
  also adds the roadmap's dated milestone paragraph.
- **[docs/roadmap.md](docs/roadmap.md)** gets a dated paragraph once a
  milestone merges; only the newest milestone carries the shrunk "remains"
  list — older milestones fold theirs forward.

## What CI runs, and when

| Workflow | Triggers | Jobs |
|---|---|---|
| `ci.yml` | push / pull_request on `main` | the gate ladder above — native engine, ANGLE render + GLES-shim drift gate, shell compile, comms stack + QUIC, JVM tests (kernel jars, JNI-header drift, `test-kernel`, canaries), lint |
| `cot-roundtrip.yml` | PRs / pushes touching `dev/g1/**` | hermetic CoT round-trip gate |
| `docs.yml` | **every PR targeting `main`** (unconditionally, so the required check always reports) | markdownlint + lychee link check on changed `*.md` |
| `docs-site.yml` | PRs / pushes touching `*.md` or `dev/docs-site/` | builds the docs site (strict); on `main`, deploys it to GitHub Pages |
| `supply-chain.yml` | Brewfile or any workflow changes | the Brewfile equals every workflow's brew installs; `brew bundle check` against the committed `Brewfile.lock.json`; osv-scanner |
| `deps-watch.yml` | PRs touching `dev/deps/deps.lock`, `cve-waivers.txt`, `keys/`, `sigs/` or the checkers; weekly (Mondays); by hand | every pin has a CPE, an Anitya id and a search word; every `gpg` pin's tarball carries a good signature from its pinned key and every `sha3` pin's matches upstream's SHA3-256 (`verify-signatures.sh`); an added or changed pin has no confirmed, unwaived CVE in NVD; weekly, every pin's confirmed and needs-review CVEs and newer upstream releases go into one open issue (`dev/deps/README.md`, issue #389) |
| `ots-profile-drift.yml` | nightly; PRs touching the checker or its fixture | the pinned OpenTAKServer cert profiles still match upstream (not a PR gate) |

Two consequences worth knowing before your first PR:

- `ci.yml`'s required checks exist only for PRs **targeting `main`**. When
  you stack a branch on an unmerged branch (base isn't `main` yet), validate
  mid-flight with the workflow's `workflow_dispatch` on your branch tip; the
  design and its rationale are recorded in `dev/g2/NOTES.md` ("Gates and
  provenance").
- The link check resolves relative links between docs — keep them working
  when you move files.

## Moving the upstream baseline

The baseline moved from 4.6 (`889eee2`) to 5.5.1.10 (`9f6893d`) on
2026-11-11, in stages, through a spike under `dev/spike/g55/` that ran
beside the 4.6 build until the re-pin
([docs/rebase-study-5.5.md](docs/rebase-study-5.5.md),
[dev/spike/g55/NOTES.md](dev/spike/g55/NOTES.md)). A later bump follows
that pattern: `refresh-patches.py` sorts `dev/g1/patches` against the new
tree, the work runs beside the shipping build until a re-pin, a G1/G2
script is reused through an opt-in `MACTAK_*` override rather than a copy
(unset, nothing changes; documented in the script's header), jars build
in CI from the pinned commit, and the spike keeps its own NOTES and trap
lineage until the re-pin.

## Moving a Homebrew pin

`Brewfile.lock.json` pins every Homebrew package the builds use and the app
ships: the version each formula's `/opt/homebrew/opt` link points to.
`build-native.sh`, `build-commo.sh`, `dev/deps/build-deps.sh` and
`app/bundle.sh` check it before they start, `make check-deps` checks every
Homebrew package the engine loads, and the supply-chain workflow fails when
CI's Homebrew has moved. CI runs `brew update` before it installs, so every
job gets Homebrew's current versions: a Homebrew release turns CI red, in
every job alike, until its pin moves. When Homebrew ships a new version:

1. Upgrade it (`brew upgrade NAME`), building anyway with
   `MACTAK_BREW_PINS=warn`.
2. Run the suites the package touches; for a library the engine loads,
   that is at least `make test-render`, `make check-deps` and
   `make test-app-bundle`.
3. `python3 dev/deps/brew-pins.py --write`, and commit `Brewfile.lock.json`
   with the result in the PR.

A new build or test tool goes into the `Brewfile` and every workflow's
`brew install` line that needs it, then `--write`. A library the app ships
does not: it gets a recipe in `dev/deps/recipes/` and a line in
`dev/deps/deps.lock` (`dev/deps/README.md`), and a bundle that ships any
Homebrew library fails (#386).

curl and ngtcp2 are built from source, static inside commo, and pinned by
`VERSION` and `SHA256` in `dev/g1/fetch-curl.sh` and
`dev/g1/fetch-ngtcp2.sh`: the tarball Homebrew's `curl` and `libngtcp2`
formulas fetch. Each script checks that before it starts
(`brew-pins.py --formula`), so a Homebrew release of either fails the
comms build the same way, until the pin moves. To move one: set `VERSION`
and `SHA256` to Homebrew's (the check prints them), update the row in
`licenses/inventory.csv` and the count in `docs/license-audit.md`, and
rebuild with `MACTAK_BREW_PINS=warn` (`fetch-curl.sh` rebuilds on its own
when openssl@3 moves; `fetch-ngtcp2.sh` only when its version does).

### Security releases: the fast path

OpenSSL is the process's one TLS library, and curl and ngtcp2 carry TLS
for commo's HTTPS and QUIC. A **security release** of any of the three
(an OpenSSL advisory, a curl release with CVEs, an ngtcp2 release that
names one) moves its pin **as soon as the suites pass**, in its own PR,
not at the next milestone and not batched with other work (ADR 0001, item
A5). The suites are `make test-app`, `make test-tls-floor`, `make
test-commo-https` and `make test-quic` for all three, plus `make
test-render`, `make check-deps` and `make test-app-bundle` for openssl@3,
which the engine loads too. Homebrew usually packages an OpenSSL patch
release within a day or two, and then CI turns red on its own; the PR says
which advisory the release answers and which of its CVEs reach macTAK
(commo uses TLS, PKCS#12 and the legacy provider, and ngtcp2 takes
OpenSSL's TLS handshake for QUIC; nothing uses OpenSSL's own QUIC stack,
CMS, DANE, ECH or the SIV modes). Check the 3.5 line's advisories at
<https://openssl-library.org/news/vulnerabilities-3.5/>; a fix the current
3.5.x lacks means the pin moves to the release that has it. Don't wait for
OSV: its scan reads lockfiles, not the fetch scripts.

## House style — NOTES, traps, CHANGELOG

The documentation culture is the repo's main asset; PRs extend it:

- Each gate lineage keeps a dated `NOTES.md` with State-first sections
  (newest milestone at top) and gate results that **quote the real log
  lines** — a claim without an artifact behind it doesn't land.
- **Traps** live in "Traps found on the way (do not rediscover these)"
  tables; numbering **continues within the lineage** (G2's tables pick up
  where earlier G2 sections left off). Each entry states what bit you **and
  what now guards it** — a trap without a guard isn't closed. If it turns
  out benign, it moves to the known-benign noise list, kept separate from
  failure signatures and struck through when actually fixed.
- Debug prints and scratch diagnostics don't survive to merge — they're
  trimmed in their own follow-up PR (the shell's `shouldTerminate` poll
  print, G2 M3.2) or never committed.
- `CHANGELOG.md` stays honest: dates are merge dates, every entry says which
  patch or trap it corresponds to.

## License

GPL-3.0 — see [LICENSE](LICENSE). By contributing you agree your
contributions are licensed under the same license inherited from upstream
ATAK-CIV.
