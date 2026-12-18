.PHONY: help hooks deps jdk-runtime check-deps check-runtime test-app-bundle kernel-jars build build-angle angle angle-from-source check-angle-patches gdal-java test-gdal-projection gen-gles-shim check-gen-gles-shim check-transplants check-ots-profiles test test-kernel test-cot-golden test-coord-golden test-rab-golden test-symbol-golden test-jni test-roundtrip test-tls test-tls-floor test-gdal-network test-commo-https test-mp-server test-quic test-render test-render-resize build-window-host test-render-window smoke-window test-shell exit-run g3-exit-servers g3-exit clean-vm-launch app test-app test-app-comms lint docs-site clean

# The android.opengl.GLES20/30 runtime is GENERATED (dev/g2/gen-gles-shim.py):
# two Java classes, the JNI bodies and the stub-mode libGLESv2. Edit the
# generator, run `make gen-gles-shim`, commit all five; CI diffs them.
GLES_SHIM_GEN   := dev/g2/gen-gles-shim.py
GLES_SHIM_JAR   := dev/spike/g0/transplants/android-port-3.1.0.jar
GLES_SHIM_GL3H  := src/khronos/OpenGL/api/GLES3/gl3.h
GLES_SHIM_OUT   := dev/g2/render/src/android/opengl/GLES20.java dev/g2/render/src/android/opengl/GLES30.java \
                   dev/g2/jni-extra/mactak_gles.c dev/g2/jni-extra/mactak_gles_stub.c

help:
	@echo "Targets:"
	@echo "  hooks          - install git hooks (git config core.hooksPath .githooks)"
	@echo "  kernel-jars    - build the takkernel jars + JNI headers from src/ (dev/g1/kernel/build-kernel-jars.sh → dev/g1/kernel-dist)"
	@echo "  build          - kernel jars + native + commo (build-kernel-jars.sh, build-native.sh, build-commo.sh)"
	@echo "  angle          - stage ANGLE (EGL/GLES on Metal) into dev/g2/angle-dist (dev/g2/fetch-angle.sh)"
	@echo "  angle-from-source - build ANGLE from a pinned upstream commit and stage it into dev/g2/angle-dist (dev/g2/build-angle.sh; ~14 GB under dev/g2/build/angle)"
	@echo "  check-angle-patches - check dev/g2/angle-patches/ still apply at the pinned ANGLE commit (seconds; CI's lint job runs it)"
	@echo "  build-angle    - kernel jars + native with ANGLE in the GLES slot (MACTAK_GLES=angle) + commo"
	@echo "  gdal-java      - G2.4b: build the GDAL SWIG Java bindings (org.gdal) against macTAK's own libgdal (dev/deps) into dev/g2/gdal-java-dist + smoke (dev/g2/fetch-gdal-java.sh)"
	@echo "  test-gdal-projection - G2.4 b.2: the engine's GdalLibrary.init + GdalDatasetProjection2 on GDAL 3 with the axis-order patch (needs build-angle + gdal-java)"
	@echo "  deps           - build macTAK's own GDAL, PROJ and libspatialite from dev/deps/deps.lock into dev/deps/dist (no curl, no OpenSSL 4; build-native.sh runs it)"
	@echo "  check-runtime  - stage the built natives as app/bundle.sh does and check every one loads only what the stage carries (#152; CI)"
	@echo "  test-app-bundle - build/MacTAK.app's natives run on their own: renders from the bundle alone, commo loads the bundle's OpenSSL legacy provider, dyld loads nothing from outside it (#152, G3.2d; dev Mac)"
	@echo "  check-deps     - guards: GDAL registers exactly dev/deps/gdal-drivers.txt; the built libraries' closure has no OpenSSL 4 and one GDAL/PROJ"
	@echo "  gen-gles-shim  - regenerate the android.opengl GLES shim (Java + JNI + stub) from the transplant jar x gl3.h"
	@echo "  check-gen-gles-shim - regenerate and fail if the committed shim files differ (CI drift gate)"
	@echo "  check-transplants - fail if a committed transplant jar is unlisted in, or differs from, its SHA256SUMS (CI gate)"
	@echo "  check-ots-profiles - fail if OpenTAKServer's upstream cert profiles differ from the copy test-tls pins (needs network; nightly CI)"
	@echo "  test           - run smoke tests (dev/g1/smoke/run.sh)"
	@echo "  test-kernel    - takkernel's own :port and :shared unit tests on Gradle 8.13 (dev/g1/kernel/test-kernel.sh; after kernel-jars)"
	@echo "  test-cot-golden - the kernel's CotEvent writes dev/g3/test/cot-golden's expected events, as the Swift port must (G3.4; after kernel-jars)"
	@echo "  test-coord-golden - 5.5's coordinate formatter and the engine's geoid write dev/g3/test/coord-golden and app/Resources/egm96-15.grid, as the Swift port must (G3.6; after kernel-jars)"
	@echo "  test-rab-golden - 5.5's range, bearing, magnetic north and range text on the engine's natives write dev/g3/test/rab-golden, as the Swift port must; the vendored WMM must be the engine's (G3.8; after kernel-jars and build-native)"
	@echo "  test-symbol-golden - the kernel's own CoT type to 2525C mapping, on 5.5's providers, writes dev/g3/test/symbol-golden, as the Swift port must; the app's renderer must draw the same codes, pixel for pixel (G3.7; after kernel-jars)"
	@echo "  test-jni       - G1.9 JNI guard/behavior unit canary on a real desktop JVM: guards mode (class-init bailouts, clean JNI_ERR) + kernel mode (Java-backed IOProviderFactory on real files) + noslf4j + missing-member (a failed class init leaves a clean JNIEnv) (dev/g1/jni-tests/run.sh; skips without a JDK)"
	@echo "  test-roundtrip - run headless round-trip tests (dev/g1/headless/run.sh)"
	@echo "  test-tls       - TLS server-purpose canary: commo accepts server certs, refuses a same-CA client-only impostor (G1.14)"
	@echo "  test-tls-floor - crypto floor canary: TLS 1.1 refused, every TLS 1.3 group reached, hybrid post-quantum included (G1.34, ADR 0001)"
	@echo "  test-gdal-network - layer files can't make GDAL reach the network: hostile VRT/GML/GeoJSON vs a loopback listener (G1.14 finding 10, issue 167)"
	@echo "  test-commo-https - commo's https path (enrollment) verifies the CA it is given, refuses another CA and a wrong host name, doesn't crash"
	@echo "  test-mp-server - commo's mission-package web server (libmicrohttpd without HTTPS) answers on its plain port and through its OpenSSL HTTPS proxy"
	@echo "  test-quic      - QUIC canary: commo streams over QUIC (ngtcp2 ossl backend), refuses a client-only impostor, names a failed handshake's cause"
	@echo "  test-render    - G2 render smoke: engine GLGlobe into an EGL pbuffer on ANGLE, bare + GeoJSON layer + MBTiles basemap (dev/g2/render/run.sh)"
	@echo "  test-render-resize - M3.1 dynamic-size exercise: --resize mid-run, bare + GeoJSON layer (surface OnSizeChangedListeners must fire)"
	@echo "  build-window-host - compile the M3.1 window-harness host dylib (WindowHost.m -> build/window-host.dylib)"
	@echo "  test-render-window - M3.1 window-surface exercise: engine into a CAMetalLayer window surface, --resize via the host's drawableSize (off-screen; CI runs it too)"
	@echo "  smoke-window   - G2 M3.0 manual gate: NSWindow -> CAMetalLayer -> eglCreateWindowSurface on ANGLE; opens a window ~3 s, writes dev/g2/build/window-smoke.ppm (needs a GUI session)"
	@echo "  app            - G3 app bundle: build/MacTAK.app, the SwiftUI app around the map (app/bundle.sh; dev Mac)"
	@echo "  test-app       - G3 Swift package: build every product, run swift test; comms legs over TCP, mutual TLS and QUIC (needs dev/g1/build-commo.sh)"
	@echo "  test-app-comms - same as test-app (G3.1's name)"
	@echo "  exit-run       - G2 exit run (dev Mac): real imagery + vector + elevation in the shell window, 10 s gesture tour, zero dropped frames (dev/g2/shell/test/exit-run.sh)"
	@echo "  g3-exit-servers - G3 exit run's OpenTAKServer (dev Mac): start it in VMPal's container engine, make the exit users, run the preflight (dev/g3/exit/servers.sh up)"
	@echo "  g3-exit        - G3 exit run (dev Mac, GUI): two app copies enroll with OpenTAKServer, connect over TLS and see each other's contact, point on screen and chats (dev/g3/test/exit-run.sh)"
	@echo "  clean-vm-launch - the bundle on a clean macOS VM (VMPal, MACTAK_CLEAN_VM): without a JDK the Java 21 panel; with one the bundled map, only the app's own libraries, commo through OpenTAKServer (dev/clean-vm/launch-test.sh)"
	@echo "  lint           - shellcheck + bash -n over dev/**/*.sh; markdownlint/actionlint if installed"
	@echo "  docs-site      - build the docs site (MkDocs, strict) into dev/docs-site/build/site"
	@echo "  clean          - remove build outputs"

hooks:
	git config core.hooksPath .githooks

kernel-jars:
	bash dev/g1/kernel/build-kernel-jars.sh

build: kernel-jars
	bash dev/g1/build-native.sh && bash dev/g1/build-commo.sh

angle:
	bash dev/g2/fetch-angle.sh && bash dev/g2/smoke/run.sh

# Not a prerequisite of build-angle, which re-stages the bundle's pair: after
# this, rebuild with `MACTAK_GLES=angle bash dev/g1/build-native.sh`.
angle-from-source:
	bash dev/g2/build-angle.sh && bash dev/g2/smoke/run.sh

check-angle-patches:
	bash dev/g2/check-angle-patches.sh

build-angle: angle kernel-jars
	MACTAK_GLES=angle bash dev/g1/build-native.sh && bash dev/g1/build-commo.sh

gdal-java:
	bash dev/g2/fetch-gdal-java.sh && bash dev/g2/smoke/run-gdal-java.sh

test-gdal-projection:
	bash dev/g2/render/run-gdal-projection.sh

deps:
	bash dev/deps/build-deps.sh

# #388: the Java runtime MacTAK.app ships, OpenJDK built from the deps.lock pin
jdk-runtime:
	bash dev/jdk/build-runtime.sh

check-deps:
	bash dev/deps/check.sh

check-runtime:
	bash dev/deps/check-runtime.sh

# #152: the app bundle runs on its own natives and data. Needs the Swift
# package's macOS 27 SDK, so a dev-Mac gate (CI runs check-runtime instead).
test-app-bundle: app
	bash app/check-bundle-runtime.sh

gen-gles-shim:
	python3 $(GLES_SHIM_GEN) $(GLES_SHIM_JAR) $(GLES_SHIM_GL3H) dev/g2/render/src/android/opengl \
		dev/g2/jni-extra/mactak_gles.c dev/g2/jni-extra/mactak_gles_stub.c

check-gen-gles-shim:
	@tmp=$$(mktemp -d) && \
	python3 $(GLES_SHIM_GEN) $(GLES_SHIM_JAR) $(GLES_SHIM_GL3H) $$tmp/opengl $$tmp/mactak_gles.c $$tmp/mactak_gles_stub.c >/dev/null && \
	ok=1; \
	for f in $(GLES_SHIM_OUT); do \
		diff -u "$$f" "$$tmp/$$(basename $$f)" >/dev/null 2>&1 || diff -u "$$f" "$$tmp/opengl/$$(basename $$f)" >/dev/null 2>&1 \
			|| { echo "[check-gen-gles-shim] DRIFT: $$f differs from generator output"; ok=0; }; \
	done; \
	rm -rf "$$tmp"; \
	[ $$ok = 1 ] && echo "[check-gen-gles-shim] OK: committed shim matches the generator" \
		|| { echo "[check-gen-gles-shim] run 'make gen-gles-shim' and commit the result"; exit 1; }

check-transplants:
	@bash dev/check-transplants.sh

check-ots-profiles:
	@python3 dev/check-ots-profiles.py

test:
	bash dev/g1/smoke/run.sh

test-kernel:
	bash dev/g1/kernel/test-kernel.sh

test-cot-golden:
	bash dev/g3/test/cot-golden.sh

test-coord-golden:
	bash dev/g3/test/coord-golden.sh

test-rab-golden:
	bash dev/g3/test/rab-golden.sh

test-symbol-golden:
	bash dev/g3/test/symbol-golden.sh

# G1.9: the JNI guard/behavior canary built by `make build`, run against
# the staged dylibs. Boots the desktop JVM twice — guards mode (empty
# classpath: class-init failures must bail neutrally, JNI_OnLoad must fail
# cleanly) and kernel mode (takkernel jars: the Java-backed IOProviderFactory
# proxy on real files). Skips when no JDK 21 is present.
test-jni:
	bash dev/g1/jni-tests/run.sh

test-roundtrip:
	bash dev/g1/headless/run.sh

test-tls:
	@bash dev/g1/headless/test/tls-purpose.sh

# G1.34 and G1.35, ADR 0001 (#315, #316): commo's TLS floor
# (patches/commo/0011) and TLS 1.2 suites with the legacy TLS compatibility
# switch (0012). Needs Homebrew's openssl@3 for s_server: LibreSSL has no
# ML-KEM.
test-tls-floor:
	@bash dev/g1/headless/test/tls-floor.sh

# G1.14 finding 10 (issue 147): opening a layer file must not make GDAL reach
# the network. Stock ogrinfo fetches from a hostile VRT and GML (the
# control); the engine's import path must not. Needs an engine build.
test-gdal-network:
	@bash dev/g1/headless/test/gdal-network.sh

# Issues #157/#146: commo's curl path (certificate enrollment's first request)
# against loopback HTTPS servers. Needs dev/g1/build-commo.sh's commo, whose
# curl is fetch-curl.sh's static build on openssl@3.
test-commo-https:
	@bash dev/g1/headless/test/commo-https.sh

test-mp-server:
	@bash dev/g1/headless/test/mp-server.sh

test-quic:
	@bash dev/g1/headless/test/quic.sh

test-render:
	bash dev/g2/render/test/gles-shim.sh
	bash dev/g2/render/test/graphics.sh
	bash dev/g2/render/test/sqlite-exception.sh
	bash dev/g2/render/test/input-bridge.sh
	bash dev/g2/render/run.sh --out dev/g2/build/render-smoke.png
	bash dev/g2/render/test/asset-icons.sh dev/g2/build/render-layer.png
	bash dev/g2/render/test/markers.sh dev/g2/build/render-markers.png
	bash dev/g2/render/test/lines.sh dev/g2/build/render-lines.png
	bash dev/g2/render/test/routes.sh dev/g2/build/render-routes.png
	bash dev/g2/render/test/visibility.sh dev/g2/build/render-visibility.png
	bash dev/g2/fixtures/make-basemap.sh
	bash dev/g2/render/run.sh --basemap dev/g2/build/fixtures/sf-graticule.mbtiles --layer dev/g1/headless/test/fixtures/sf-landmarks.geojson --out dev/g2/build/render-basemap.png
	bash dev/g2/render/test/basemap-gate.sh
	bash dev/g2/render/test/geotiff.sh
	bash dev/g2/render/test/elevation.sh
	bash dev/g2/render/test/gdal-network.sh

test-render-resize:
	# M3.1: first real caller of NativeEgl.resize — pbuffer rebuild mid-run,
	# gated on the surface's OnSizeChangedListeners; GLMapView reads
	# width/height per frame, so the content-pixel check proves uptake.
	bash dev/g2/render/run.sh --resize 384x256 --out dev/g2/build/render-resize.png
	bash dev/g2/render/run.sh --layer dev/g1/headless/test/fixtures/sf-landmarks.geojson \
		--resize 384x256 --out dev/g2/build/render-resize-layer.png

build-window-host:
	bash dev/g2/render/build-window-host.sh

# M3.1 window-surface exercise: the engine renders into a CAMetalLayer
# window surface (a bare layer host — see WindowHost.m for why there is no
# NSWindow); the mid-run resize goes through the host's drawableSize first
# (the host's truth), then ctx.resize() proves EGL tracks it. Off-screen,
# so it needs no GUI session and CI runs it too. The readback PNGs are the
# artifacts.
test-render-window: build-window-host
	bash dev/g2/render/run.sh --window 640x480 --resize 384x256 --frames 6 \
		--out dev/g2/build/render-window.png
	bash dev/g2/render/run.sh --window 640x480 --resize 384x256 \
		--layer dev/g1/headless/test/fixtures/sf-landmarks.geojson \
		--out dev/g2/build/render-window-layer.png
	bash dev/g2/render/run.sh --window 4200x256 --resize 4400x300 --frames 4
	bash dev/g2/render/run.sh --window 640x480 --resize 384x256 --resize-race 512x320 --frames 4 \
		--out dev/g2/build/render-window-race.png

# M3.2 shell compile (no run): since G3.0 the harness is a product of the
# Swift package at app/ (swift build) — what CI can do without a GUI session.
build-shell:
	bash dev/g2/shell/run.sh --compile-only

# M3.2 dev-Mac GUI gate: the AppKit shell boots the JVM in-process (libjli →
# JNI_CreateJavaVM), opens an NSWindow over its own CAMetalLayer and upcalls
# WindowApp.start; the render thread lifts the RenderSmoke body, draws
# Globe+layers into the window and parks. The window auto-closes --linger ms
# after the first presented frame; the readback PNG is the artifact.
test-shell: build-shell
	bash dev/g2/shell/run.sh --out dev/g2/build/shell-frame.png
	bash dev/g2/shell/test/exit-code.sh
	bash dev/g2/shell/test/live.sh
	bash dev/g2/shell/test/gestures.sh

# G2's exit run (dev Mac, GUI session, network once): real NAIP imagery +
# landmarks + 3DEP terrain in the shell's window under a 10 s gesture tour;
# passes on zero dropped frames, and reports fps, GC pauses, peak memory and
# cold start in dev/g2/build/exit-run.txt (dev/g2/NOTES.md "The 60 fps gate").
exit-run: build-shell
	bash dev/g2/shell/test/exit-run.sh

# The G3 exit run's server: OpenTAKServer in VMPal's container engine
# (dev/g3/NOTES.md "The G3 exit"). `servers.sh preflight`, `stop` and
# `reset` are run directly.
g3-exit-servers:
	bash dev/g3/exit/servers.sh up

# The G3 exit run itself (dev/g3/NOTES.md "The G3 exit"): needs the server
# up (g3-exit-servers), a GUI session and Screen Recording for the terminal.
g3-exit: app
	bash dev/g3/test/exit-run.sh

# #386 PR g: the bundle on a clean macOS VM, reverted to its snapshot each
# run (dev/clean-vm/launch-test.sh). Needs VMPal, MACTAK_CLEAN_VM and
# OpenTAKServer up (g3-exit-servers).
clean-vm-launch: app
	bash dev/clean-vm/launch-test.sh

# G3: the SwiftUI app as build/MacTAK.app (engine, ANGLE, classes and the
# map's starting data inside; a development bundle for this Mac).
app:
	bash app/bundle.sh

# G3: every product of the Swift package builds, and its tests pass (no GUI,
# no engine: CI runs it). The package links commo (G3.2): a built commo in
# dev/g1/native-dist (dev/g1/build-commo.sh; CI's shell job downloads the
# comms job's) and src/. The comms tests run every leg: TCP, mutual TLS
# and QUIC, whose fake server runs in the aioquic venv (quic-venv.sh).
# NSUnbufferedIO: XCTest's lines reach a pipe (CI's log) as they happen.
# commo's enrollment writes legacy PKCS#12 (RC2/3DES), so OpenSSL needs its
# legacy provider. dev/deps' OpenSSL looks only in a root-only empty
# MODULESDIR (#386), so the tests point OPENSSL_MODULES at dist's, as the
# app points it at its Frameworks (CommsRuntime.swift).
test-app:
	@[ -f dev/g1/native-dist/libcommoncommo.dylib ] \
		|| { echo "test-app: no commo in dev/g1/native-dist — run dev/g1/build-commo.sh" >&2; exit 1; }
	swift build --package-path app --build-tests
	@python="$$(bash dev/g1/headless/test/quic-venv.sh)" && \
		NSUnbufferedIO=YES MACTAK_QUIC_PYTHON="$$python" MACTAK_REQUIRE_ALL_LEGS=1 \
		OPENSSL_MODULES="$${OPENSSL_MODULES:-$${MACTAK_DEPS_DIST:-$(CURDIR)/dev/deps/dist}/lib/ossl-modules}" \
		swift test --package-path app

# G3.1's name for the comms tests, which test-app now runs.
test-app-comms: test-app

# M3.0 manual gate (dev Mac, GUI session): `angle` stages the ANGLE pair and
# runs the headless pbuffer canary first, then the window opens for ~3 s and
# auto-closes, leaving the pre-swap readback as the artifact.
smoke-window: angle
	@mkdir -p dev/g2/build
	MACTAK_SMOKE_PPM=dev/g2/build/window-smoke.ppm bash dev/g2/smoke/run-window.sh

# bash -n + shellcheck over the dev shell tree; markdownlint over the repo's
# own docs ('!src/': the read-only upstream pin isn't held to our rules, and
# CI's docs job lints only PR-changed *.md, so it never sees src either);
# actionlint over the workflows; every action pinned to a commit SHA.
# Optional tools absent on PATH are skipped.
lint:
	@git ls-files -z 'dev/**/*.sh' 'app/*.sh' 'dev/g1/headless/atak-headless' | xargs -0 -n1 bash -n
	@bash dev/check-trap-exec.sh
	@bash dev/check-pipefail-grep.sh
	@bash dev/check-pinned-actions.sh
	@python3 -I dev/deps/check-osv-waivers.py
	@if command -v shellcheck >/dev/null 2>&1; then \
		git ls-files -z 'dev/**/*.sh' 'app/*.sh' 'dev/g1/headless/atak-headless' | xargs -0 -n1 shellcheck -x; \
	else \
		echo "[lint] skip: shellcheck not installed"; \
	fi
	@if command -v markdownlint-cli2 >/dev/null 2>&1; then \
		markdownlint-cli2 '**/*.md' '!src/**/*.md'; \
	else \
		echo "[lint] skip: markdownlint-cli2 not installed"; \
	fi
	@if command -v actionlint >/dev/null 2>&1; then \
		actionlint; \
	else \
		echo "[lint] skip: actionlint not installed"; \
	fi

docs-site:
	@bash dev/docs-site/build.sh

clean:
	rm -rf build app/.build dev/g1/native-dist dev/g1/build-commo dev/g1/build-ngtcp2 dev/g1/kernel-dist dev/g1/kernel/build dev/g1/headless/build dev/g2/angle-dist dev/g2/build dev/docs-site/build
