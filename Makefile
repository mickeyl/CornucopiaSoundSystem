.PHONY: help run build test release sid-tools-install sid-tools-check sid-spike sid-parity-projects sid-parity-fixtures sid-parity sid-factory-tour sid-file sid-import-sounds sid-project-run ocs-tools-install ocs-tools-check ocs-check-raster-budget ocs-smoke-projects ocs-smoke-trace ocs-parity-projects ocs-parity-fixtures ocs-parity ocs-parity-showcase ocs-music-previews ocs-sketch ocs-project-trace ocs-project-run ocs-project-run-showcase clean

.DEFAULT_GOAL := help

OCS_SMOKE_PROJECTS_DIR ?= /tmp/paulinche-ocs-smoke-projects
OCS_SMOKE_TESTS_DIR ?= /tmp/paulinche-ocs-smoke-tests
OCS_SMOKE_DISK_DIR ?= /tmp/paulinche-ocs-smoke-disk
OCS_MUSIC_PREVIEWS_DIR ?= /tmp/paulinche-ocs-music-previews
OCS_PROJECT_TEST_DIR ?= /tmp/paulinche-ocs-project-test
OCS_SKETCH_PATH ?= /tmp/paulinche-ocs-sketch.paulinche
OCS_PROFILE ?= a500-ocs-pal-512k
OCS_TRACE_FRAMES ?= 360
OCS_TRACE_TIMEOUT ?= 120s
OCS_SMOKE_DISK_TIMEOUT ?= 180s
OCS_PARITY_PROJECTS_DIR ?= /tmp/paulinche-ocs-parity-projects
OCS_PARITY_TESTS_DIR ?= /tmp/paulinche-ocs-parity-tests
OCS_PARITY_DISK_DIR ?= /tmp/paulinche-ocs-parity-disk
OCS_PARITY_TIMEOUT ?= 75s
override OCS_TRACE_HARD_MAX_RASTER := 30
OCS_TRACE_MAX_RASTER ?= $(OCS_TRACE_HARD_MAX_RASTER)
KICKSTART_ROM ?= $(HOME)/Downloads/amiga-kickstarts-1/Kickstart-v1.1-rev31.34-1985-Commodore-A1000.NTSC.rom
PAULINCHE_CLI := .build/debug/paulinche
PYTHON ?= python3
BREW ?= brew
OCS_BREW_FORMULAE := libxmp fs-uae-emulator fs-uae-launcher m68k-elf-binutils m68k-elf-gcc coreutils
OCS_BREW_TAPS := vanille/local
SID_BREW_FORMULAE := tass64 vice
SID_SPIKE_DIR ?= /tmp/paulinche-sid-spike
SID_PARITY_PROJECTS_DIR ?= /tmp/paulinche-sid-parity-projects
SID_PARITY_TESTS_DIR ?= /tmp/paulinche-sid-parity-tests
SID_FACTORY_TOUR_PATH ?= /tmp/paulinche-sid-factory-tour.paulinche

help: ## Diese Übersicht anzeigen
	@echo "Paulinche — verfügbare Targets:"
	@echo ""
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*## "} {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'
	@echo ""
	@echo "OCS overrides:"
	@echo "  OCS_TRACE_MAX_RASTER=$(OCS_TRACE_MAX_RASTER) (hard max $(OCS_TRACE_HARD_MAX_RASTER))  OCS_TRACE_FRAMES=$(OCS_TRACE_FRAMES)  OCS_TRACE_TIMEOUT=$(OCS_TRACE_TIMEOUT)"
	@echo "  PROJECT=<file.paulinche>  OCS_SKETCH_PATH=$(OCS_SKETCH_PATH)"
	@echo "  KICKSTART_ROM=$(KICKSTART_ROM)"
	@echo "  BREW=$(BREW)"
	@echo ""

release: ## Signiertes und notarisiertes macOS-Release bauen (Apple Silicon, NOTARIZE-Profil)
	$(PYTHON) Scripts/release-macos.py

run: ## App bauen und starten (TRACE-Logging, öffnet Fenster)
	Scripts/run-paulinche-app.sh

build: ## Nur das App-Target bauen
	swift build --product PaulincheApp

test: ## Testsuite ausführen
	swift test

ocs-tools-install: ## OCS-Toolchain via Homebrew einrichten
	@command -v "$(BREW)" >/dev/null 2>&1 || { echo "Homebrew not found. Install it from https://brew.sh first."; exit 127; }
	$(BREW) update
	@set -e; \
	for tap in $(OCS_BREW_TAPS); do \
		$(BREW) tap "$$tap"; \
	done
	$(BREW) install $(OCS_BREW_FORMULAE)
	$(BREW) install vanille/local/vasm
	@set -e; \
	brew_prefix=$$("$(BREW)" --prefix); \
	fs_uae_src="/Applications/FS-UAE.app/Contents/MacOS/fs-uae"; \
	if [ ! -x "$$fs_uae_src" ]; then \
		fs_uae_src=$$(find "$$brew_prefix/Caskroom/fs-uae-emulator" -path '*/FS-UAE.app/Contents/MacOS/fs-uae' -type f 2>/dev/null | sort | tail -n 1); \
	fi; \
	if [ -n "$$fs_uae_src" ] && [ -x "$$fs_uae_src" ]; then \
		ln -sf "$$fs_uae_src" "$$brew_prefix/bin/fs-uae"; \
	fi; \
	fs_uae_launcher_src="/Applications/FS-UAE Launcher.app/Contents/MacOS/fs-uae-launcher"; \
	if [ ! -x "$$fs_uae_launcher_src" ]; then \
		fs_uae_launcher_src=$$(find "$$brew_prefix/Caskroom/fs-uae-launcher" -path '*/FS-UAE Launcher.app/Contents/MacOS/fs-uae-launcher' -type f 2>/dev/null | sort | tail -n 1); \
	fi; \
	if [ -n "$$fs_uae_launcher_src" ] && [ -x "$$fs_uae_launcher_src" ]; then \
		ln -sf "$$fs_uae_launcher_src" "$$brew_prefix/bin/fs-uae-launcher"; \
	fi
	$(MAKE) ocs-tools-check

ocs-tools-check: ## OCS-Toolchain und ROM-Pfad prüfen
	@set -e; \
	missing=0; \
	for tool in swift vasmm68k_mot m68k-elf-gcc m68k-elf-as gtimeout; do \
		if command -v "$$tool" >/dev/null 2>&1; then \
			printf "ok  %s\n" "$$tool"; \
		else \
			printf "miss %s\n" "$$tool"; \
			missing=1; \
		fi; \
	done; \
	if command -v fs-uae >/dev/null 2>&1; then \
		printf "ok  fs-uae\n"; \
	elif [ -x "/Applications/FS-UAE.app/Contents/MacOS/fs-uae" ]; then \
		printf "ok  fs-uae (/Applications/FS-UAE.app)\n"; \
	else \
		printf "miss fs-uae\n"; \
		missing=1; \
	fi; \
	if command -v fs-uae-launcher >/dev/null 2>&1; then \
		printf "ok  fs-uae-launcher\n"; \
	elif [ -x "/Applications/FS-UAE Launcher.app/Contents/MacOS/fs-uae-launcher" ]; then \
		printf "ok  fs-uae-launcher (/Applications/FS-UAE Launcher.app)\n"; \
	else \
		printf "miss fs-uae-launcher\n"; \
		missing=1; \
	fi; \
	if "$(BREW)" --prefix libxmp >/dev/null 2>&1; then \
		printf "ok  libxmp\n"; \
	else \
		printf "miss libxmp\n"; \
		missing=1; \
	fi; \
	if [ -f "$(KICKSTART_ROM)" ]; then \
		printf "ok  KICKSTART_ROM=%s\n" "$(KICKSTART_ROM)"; \
	else \
		printf "warn KICKSTART_ROM not found: %s\n" "$(KICKSTART_ROM)"; \
		printf "     Provide a legally owned Kickstart ROM or override KICKSTART_ROM=...\n"; \
	fi; \
	exit "$$missing"

sid-tools-install: ## C64-Toolchain (64tass, VICE) via Homebrew einrichten
	@command -v "$(BREW)" >/dev/null 2>&1 || { echo "Homebrew not found. Install it from https://brew.sh first."; exit 127; }
	$(BREW) install $(SID_BREW_FORMULAE)
	$(MAKE) sid-tools-check

sid-tools-check: ## C64-Toolchain prüfen
	@set -e; \
	missing=0; \
	for tool in swift x64sc; do \
		if command -v "$$tool" >/dev/null 2>&1; then \
			printf "ok  %s\n" "$$tool"; \
		else \
			printf "miss %s\n" "$$tool"; \
			missing=1; \
		fi; \
	done; \
	if command -v 64tass >/dev/null 2>&1 || command -v tass64 >/dev/null 2>&1; then \
		printf "ok  64tass\n"; \
	else \
		printf "miss 64tass\n"; \
		missing=1; \
	fi; \
	exit "$$missing"

sid-spike: ## 6510-Minimalprogramm in VICE ausführen und SID-Registertrace prüfen
	$(PYTHON) Studies/SIDToolchainSpike/run_spike.py --build-dir "$(SID_SPIKE_DIR)"

sid-parity-projects: ## Kleine deterministische SID-Paritätsprojekte generieren
	swift build --product paulinche
	rm -rf "$(SID_PARITY_PROJECTS_DIR)"
	$(PAULINCHE_CLI) make-sid-parity-projects "$(SID_PARITY_PROJECTS_DIR)"

sid-parity-fixtures: sid-tools-check sid-parity-projects ## 6510-Player in VICE Schreibzugriff für Schreibzugriff gegen den Host-Kernel prüfen
	@rm -rf "$(SID_PARITY_TESTS_DIR)"
	@mkdir -p "$(SID_PARITY_TESTS_DIR)"
	@set -e; \
	for project in "$(SID_PARITY_PROJECTS_DIR)"/*.paulinche; do \
		name=$$(basename "$$project" .paulinche); \
		printf "%s: " "$$name"; \
		$(PAULINCHE_CLI) export-sid-test "$$project" --output "$(SID_PARITY_TESTS_DIR)/$$name" >/dev/null; \
		$(MAKE) -s -C "$(SID_PARITY_TESTS_DIR)/$$name" parity; \
	done
	@printf "sid-parity-modulation with display: "
	@$(MAKE) -s -C "$(SID_PARITY_TESTS_DIR)/sid-parity-modulation" parity-showcase
	@printf "sid-parity-sample-voice with display: "
	@$(MAKE) -s -C "$(SID_PARITY_TESTS_DIR)/sid-parity-sample-voice" parity-showcase

sid-parity: sid-tools-check ## PROJECT als C64-Testprojekt exportieren und gegen den Host-Kernel prüfen
	@test -n "$(PROJECT)" || { echo "Usage: make sid-parity PROJECT=/path/song.paulinche"; exit 2; }
	swift build --product paulinche
	@set -e; \
	output="$(SID_PARITY_TESTS_DIR)/$$(basename "$(PROJECT)" .paulinche)"; \
	mkdir -p "$(SID_PARITY_TESTS_DIR)"; \
	$(PAULINCHE_CLI) export-sid-test "$(PROJECT)" --output "$$output"; \
	$(MAKE) -s -C "$$output" parity

sid-factory-tour: sid-tools-check ## Alle SID-Werksinstrumente als Song speichern und in VICE gegen den Host-Kernel prüfen
	swift build --product paulinche
	$(PAULINCHE_CLI) make-sid-factory-tour "$(SID_FACTORY_TOUR_PATH)"
	@$(MAKE) -s sid-parity PROJECT="$(SID_FACTORY_TOUR_PATH)"

sid-file: sid-tools-check ## PROJECT als .sid-Datei nach OUTPUT exportieren und in vsid gegen den Host-Kernel prüfen
	@test -n "$(PROJECT)" || { echo "Usage: make sid-file PROJECT=/path/song.paulinche [OUTPUT=/path/song.sid]"; exit 2; }
	swift build --product paulinche
	@set -e; \
	output="$(SID_PARITY_TESTS_DIR)/$$(basename "$(PROJECT)" .paulinche)"; \
	mkdir -p "$(SID_PARITY_TESTS_DIR)"; \
	$(PAULINCHE_CLI) export-sid-test "$(PROJECT)" --output "$$output" >/dev/null; \
	$(MAKE) -s -C "$$output" check-sid; \
	destination="$(if $(OUTPUT),$(OUTPUT),$(basename $(PROJECT)).sid)"; \
	cp "$$output/build/song.sid" "$$destination"; \
	echo "Saved $$destination"

sid-import-sounds: ## Klänge einer SID-Datei (SID=…) als Instrumente nach OUTPUT importieren; RENDER=Ordner rendert Aufnahme und Import
	@test -n "$(SID)" || { echo "Usage: make sid-import-sounds SID=/path/tune.sid [OUTPUT=/path/sounds.paulinche] [SONG=n] [DURATION=90] [RENDER=/path/folder]"; exit 2; }
	swift build --product paulinche
	@$(PAULINCHE_CLI) import-sid-sounds "$(SID)" \
		--output "$(if $(OUTPUT),$(OUTPUT),$(basename $(SID)) (sounds).paulinche)" \
		$(if $(SONG),--song $(SONG)) $(if $(DURATION),--seconds $(DURATION)) $(if $(RENDER),--render "$(RENDER)")

sid-project-run: sid-tools-check ## Eigenes PROJECT exportieren und mit Anzeige in VICE abspielen
	@test -n "$(PROJECT)" || { echo "Usage: make sid-project-run PROJECT=/path/song.paulinche"; exit 2; }
	@test -f "$(PROJECT)" || { echo "Missing PROJECT=$(PROJECT)"; exit 2; }
	swift build --product paulinche
	@set -e; \
	output="$(SID_PARITY_TESTS_DIR)/$$(basename "$(PROJECT)" .paulinche)"; \
	mkdir -p "$(SID_PARITY_TESTS_DIR)"; \
	$(PAULINCHE_CLI) export-sid-test "$(PROJECT)" --output "$$output"; \
	$(MAKE) -s -C "$$output" run

ocs-check-raster-budget:
	@case "$(OCS_TRACE_MAX_RASTER)" in ''|*[!0-9]*) echo "OCS_TRACE_MAX_RASTER must be an integer from 0 through $(OCS_TRACE_HARD_MAX_RASTER)."; exit 2;; esac
	@test "$(OCS_TRACE_MAX_RASTER)" -le "$(OCS_TRACE_HARD_MAX_RASTER)" || { echo "OCS_TRACE_MAX_RASTER=$(OCS_TRACE_MAX_RASTER) exceeds the hard OCS limit of $(OCS_TRACE_HARD_MAX_RASTER)."; exit 2; }

ocs-smoke-projects: ## OCS-Smoke-Projekte generieren
	swift build --product paulinche
	rm -rf "$(OCS_SMOKE_PROJECTS_DIR)"
	$(PAULINCHE_CLI) make-ocs-smoke-projects "$(OCS_SMOKE_PROJECTS_DIR)"

ocs-parity-projects: ## Kleine deterministische OCS-Paritätsprojekte generieren
	swift build --product paulinche
	rm -rf "$(OCS_PARITY_PROJECTS_DIR)"
	$(PAULINCHE_CLI) make-ocs-parity-projects "$(OCS_PARITY_PROJECTS_DIR)"

ocs-parity-fixtures: ocs-parity-projects ## Lautstärke, Gxx, Hxx und Wavetable-Makros tickgenau prüfen
	@test -f "$(KICKSTART_ROM)" || { echo "Missing KICKSTART_ROM=$(KICKSTART_ROM)"; exit 2; }
	@rm -rf "$(OCS_PARITY_TESTS_DIR)" "$(OCS_PARITY_DISK_DIR)"
	@mkdir -p "$(OCS_PARITY_TESTS_DIR)" "$(OCS_PARITY_DISK_DIR)/dh0/C" "$(OCS_PARITY_DISK_DIR)/dh0/S"
	@set -e; \
	ids=""; \
	for project in "$(OCS_PARITY_PROJECTS_DIR)"/*.paulinche; do \
		id=$$(basename "$$project" .paulinche); \
		num=$$(echo "$$id" | cut -d- -f2); \
		ids="$$ids $$num:$$id"; \
		out="$(OCS_PARITY_TESTS_DIR)/$$id.ocs-test"; \
		echo "== assembling parity $$id =="; \
		$(PAULINCHE_CLI) export-ocs-test "$$project" --profile "$(OCS_PROFILE)" --output "$$out" --trace-name "$$num.trace" >/dev/null; \
		frames=$$($(PYTHON) -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["ticks"]))' "$$out/reference-trace.json"); \
		$(MAKE) -C "$$out" TRACE_FRAMES="$$frames" assemble-trace >/dev/null; \
		cp "$$out/build/paulinche_trace" "$(OCS_PARITY_DISK_DIR)/dh0/C/t$$num"; \
		cp "$$out/build/Echo" "$(OCS_PARITY_DISK_DIR)/dh0/C/Echo"; \
		cp "$$out/fs-uae.conf" "$(OCS_PARITY_DISK_DIR)/fs-uae.conf"; \
		cp "$$out/run-emulator.sh" "$(OCS_PARITY_DISK_DIR)/run-emulator.sh"; \
	done; \
	chmod +x "$(OCS_PARITY_DISK_DIR)/run-emulator.sh"; \
	{ echo "C:Echo"; for entry in $$ids; do echo "C:t$${entry%%:*}"; done; } > "$(OCS_PARITY_DISK_DIR)/dh0/S/startup-sequence"; \
	echo "== booting once for $$(echo $$ids | wc -w | tr -d ' ') parity fixtures =="; \
	status=0; \
	if command -v gtimeout >/dev/null 2>&1; then limiter="gtimeout $(OCS_PARITY_TIMEOUT)"; \
	elif command -v timeout >/dev/null 2>&1; then limiter="timeout $(OCS_PARITY_TIMEOUT)"; \
	else limiter=""; fi; \
	( cd "$(OCS_PARITY_DISK_DIR)" && KICKSTART_ROM="$(KICKSTART_ROM)" $$limiter ./run-emulator.sh ) || status=$$?; \
	if [ "$$status" -ne 0 ] && [ "$$status" -ne 124 ]; then exit "$$status"; fi; \
	for entry in $$ids; do \
		num=$${entry%%:*}; id=$${entry#*:}; \
		out="$(OCS_PARITY_TESTS_DIR)/$$id.ocs-test"; \
		trace="$(OCS_PARITY_DISK_DIR)/dh0/$$num.trace"; \
		frames=$$($(PYTHON) -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["ticks"]))' "$$out/reference-trace.json"); \
		echo "== comparing $$id =="; \
		$(PYTHON) "$$out/tools/check_trace.py" "$$trace" --frames "$$frames" --ignore-raster; \
		$(PYTHON) "$$out/tools/compare_parity.py" "$$out/reference-trace.json" "$$trace"; \
	done

ocs-parity: ## PROJECT tickgenau prüfen; 20 Rasterlinien als Ziel, 30 als harte Grenze
	@test -n "$(PROJECT)" || { echo "Usage: make ocs-parity PROJECT=/path/song.paulinche"; exit 2; }
	@test -f "$(PROJECT)" || { echo "Missing PROJECT=$(PROJECT)"; exit 2; }
	@test -f "$(KICKSTART_ROM)" || { echo "Missing KICKSTART_ROM=$(KICKSTART_ROM)"; exit 2; }
	swift build --product paulinche
	rm -rf "$(OCS_PROJECT_TEST_DIR)"
	$(PAULINCHE_CLI) export-ocs-test "$(PROJECT)" --profile "$(OCS_PROFILE)" --output "$(OCS_PROJECT_TEST_DIR)"
	$(MAKE) -C "$(OCS_PROJECT_TEST_DIR)" KICKSTART_ROM="$(KICKSTART_ROM)" TRACE_TIMEOUT="$(OCS_TRACE_TIMEOUT)" parity

ocs-parity-showcase: ## PROJECT mit Showcase-Skin gegen denselben Tick-Vertrag prüfen
	@test -n "$(PROJECT)" || { echo "Usage: make ocs-parity-showcase PROJECT=/path/song.paulinche"; exit 2; }
	@test -f "$(PROJECT)" || { echo "Missing PROJECT=$(PROJECT)"; exit 2; }
	@test -f "$(KICKSTART_ROM)" || { echo "Missing KICKSTART_ROM=$(KICKSTART_ROM)"; exit 2; }
	swift build --product paulinche
	rm -rf "$(OCS_PROJECT_TEST_DIR)"
	$(PAULINCHE_CLI) export-ocs-test "$(PROJECT)" --profile "$(OCS_PROFILE)" --output "$(OCS_PROJECT_TEST_DIR)" --display showcase
	$(MAKE) -C "$(OCS_PROJECT_TEST_DIR)" KICKSTART_ROM="$(KICKSTART_ROM)" TRACE_TIMEOUT="$(OCS_TRACE_TIMEOUT)" parity-showcase

ocs-smoke-trace: ocs-check-raster-budget ocs-smoke-projects ## Alle OCS-Smokes auf einer gemeinsamen Disk in einem Boot tracen
	@test -f "$(KICKSTART_ROM)" || { echo "Missing KICKSTART_ROM=$(KICKSTART_ROM)"; exit 2; }
	@rm -rf "$(OCS_SMOKE_TESTS_DIR)" "$(OCS_SMOKE_DISK_DIR)"
	@mkdir -p "$(OCS_SMOKE_TESTS_DIR)" "$(OCS_SMOKE_DISK_DIR)/dh0/C" "$(OCS_SMOKE_DISK_DIR)/dh0/S"
	@set -e; \
	ids=""; \
	for project in "$(OCS_SMOKE_PROJECTS_DIR)"/*.paulinche; do \
		id=$$(basename "$$project" .paulinche); \
		num=$${id%%-*}; \
		ids="$$ids $$num:$$id"; \
		out="$(OCS_SMOKE_TESTS_DIR)/$$id.ocs-test"; \
		echo "== assembling $$id =="; \
		$(PAULINCHE_CLI) export-ocs-test "$$project" --profile "$(OCS_PROFILE)" --output "$$out" --trace-name "$$num.trace" >/dev/null; \
		$(MAKE) -C "$$out" TRACE_FRAMES="$(OCS_TRACE_FRAMES)" assemble-trace >/dev/null; \
		cp "$$out/build/paulinche_trace" "$(OCS_SMOKE_DISK_DIR)/dh0/C/t$$num"; \
		cp "$$out/build/Echo" "$(OCS_SMOKE_DISK_DIR)/dh0/C/Echo"; \
		cp "$$out/fs-uae.conf" "$(OCS_SMOKE_DISK_DIR)/fs-uae.conf"; \
		cp "$$out/run-emulator.sh" "$(OCS_SMOKE_DISK_DIR)/run-emulator.sh"; \
	done; \
	chmod +x "$(OCS_SMOKE_DISK_DIR)/run-emulator.sh"; \
	{ echo "C:Echo"; for entry in $$ids; do echo "C:t$${entry%%:*}"; done; } > "$(OCS_SMOKE_DISK_DIR)/dh0/S/startup-sequence"; \
	echo "== booting once for $$(echo $$ids | wc -w | tr -d ' ') fixtures =="; \
	status=0; \
	if command -v gtimeout >/dev/null 2>&1; then limiter="gtimeout $(OCS_SMOKE_DISK_TIMEOUT)"; \
	elif command -v timeout >/dev/null 2>&1; then limiter="timeout $(OCS_SMOKE_DISK_TIMEOUT)"; \
	else limiter=""; fi; \
	( cd "$(OCS_SMOKE_DISK_DIR)" && KICKSTART_ROM="$(KICKSTART_ROM)" $$limiter ./run-emulator.sh ) || status=$$?; \
	if [ "$$status" -ne 0 ] && [ "$$status" -ne 124 ]; then exit "$$status"; fi; \
	for entry in $$ids; do \
		num=$${entry%%:*}; id=$${entry#*:}; \
		echo "== checking $$id =="; \
		$(PYTHON) "$(OCS_SMOKE_TESTS_DIR)/$$id.ocs-test/tools/check_trace.py" "$(OCS_SMOKE_DISK_DIR)/dh0/$$num.trace" --frames "$(OCS_TRACE_FRAMES)" --max-raster "$(OCS_TRACE_MAX_RASTER)"; \
	done

ocs-music-previews: ocs-smoke-projects ## Musikalische OCS-Fixtures als WAV rendern
	@rm -rf "$(OCS_MUSIC_PREVIEWS_DIR)"
	@mkdir -p "$(OCS_MUSIC_PREVIEWS_DIR)"
	@set -e; \
	for id in 07-bass-lead-drums 08-wavetable-arp-drums 09-four-channel-groove; do \
		$(PAULINCHE_CLI) render-project "$(OCS_SMOKE_PROJECTS_DIR)/$$id.paulinche" "$(OCS_MUSIC_PREVIEWS_DIR)/$$id.wav" 44100; \
	done
	@echo "WAV previews: $(OCS_MUSIC_PREVIEWS_DIR)"

ocs-sketch: ## Leeres OCS-Starterprojekt mit sicherer Instrumentenbank erzeugen
	swift build --product paulinche
	$(PAULINCHE_CLI) make-ocs-sketch-project "$(OCS_SKETCH_PATH)"
	@echo "Sketch project: $(OCS_SKETCH_PATH)"

ocs-project-trace: ocs-check-raster-budget ## Eigenes PROJECT exportieren und im Emulator tracen
	@test -n "$(PROJECT)" || { echo "Usage: make ocs-project-trace PROJECT=/path/song.paulinche"; exit 2; }
	@test -f "$(PROJECT)" || { echo "Missing PROJECT=$(PROJECT)"; exit 2; }
	@test -f "$(KICKSTART_ROM)" || { echo "Missing KICKSTART_ROM=$(KICKSTART_ROM)"; exit 2; }
	swift build --product paulinche
	rm -rf "$(OCS_PROJECT_TEST_DIR)"
	$(PAULINCHE_CLI) export-ocs-test "$(PROJECT)" --profile "$(OCS_PROFILE)" --output "$(OCS_PROJECT_TEST_DIR)"
	$(MAKE) -C "$(OCS_PROJECT_TEST_DIR)" KICKSTART_ROM="$(KICKSTART_ROM)" TRACE_FRAMES="$(OCS_TRACE_FRAMES)" TRACE_TIMEOUT="$(OCS_TRACE_TIMEOUT)" TRACE_MAX_RASTER="$(OCS_TRACE_MAX_RASTER)" trace

ocs-project-run: ## Eigenes PROJECT exportieren und in FS-UAE starten
	@test -n "$(PROJECT)" || { echo "Usage: make ocs-project-run PROJECT=/path/song.paulinche"; exit 2; }
	@test -f "$(PROJECT)" || { echo "Missing PROJECT=$(PROJECT)"; exit 2; }
	@test -f "$(KICKSTART_ROM)" || { echo "Missing KICKSTART_ROM=$(KICKSTART_ROM)"; exit 2; }
	swift build --product paulinche
	rm -rf "$(OCS_PROJECT_TEST_DIR)"
	$(PAULINCHE_CLI) export-ocs-test "$(PROJECT)" --profile "$(OCS_PROFILE)" --output "$(OCS_PROJECT_TEST_DIR)"
	$(MAKE) -C "$(OCS_PROJECT_TEST_DIR)" KICKSTART_ROM="$(KICKSTART_ROM)" run

ocs-project-run-showcase: ## Eigenes PROJECT mit der visuellen OCS-Demo starten
	@test -n "$(PROJECT)" || { echo "Usage: make ocs-project-run-showcase PROJECT=/path/song.paulinche"; exit 2; }
	@test -f "$(PROJECT)" || { echo "Missing PROJECT=$(PROJECT)"; exit 2; }
	@test -f "$(KICKSTART_ROM)" || { echo "Missing KICKSTART_ROM=$(KICKSTART_ROM)"; exit 2; }
	swift build --product paulinche
	rm -rf "$(OCS_PROJECT_TEST_DIR)"
	$(PAULINCHE_CLI) export-ocs-test "$(PROJECT)" --profile "$(OCS_PROFILE)" --output "$(OCS_PROJECT_TEST_DIR)" --display showcase
	$(MAKE) -C "$(OCS_PROJECT_TEST_DIR)" KICKSTART_ROM="$(KICKSTART_ROM)" run-showcase

clean: ## Build-Artefakte entfernen
	swift package clean
