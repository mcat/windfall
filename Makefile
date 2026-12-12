# windfall build and install.
#
#   make build      release build of windfall (no Core AI), windfall-optimize
#                   and windfall-vm-canary, the stand-in process the VM tier copies
#   make lab        release build of windfall-lab, which runs local stand-in models
#   make test       run all tests, in a windfall home of their own (tools/with-test-home.sh)
#   make eval       run the dev eval set with the release build
#   make suites     run the model-free suites (risk, retrieval, lint, contamination)
#   make sandbox    run the sandbox probes (rerun after every macOS update)
#   make e2e        run the pty end-to-end checks of wf, Ctrl-G and windfall shell
#   make install    copy the binary and its recipe bundle to $(BINDIR)
#   make uninstall  remove them again
#   make dist       pack the binary and its recipe bundle into dist/ for a release
#
# The recipe library ships as windfall_WindfallRecall.bundle. It must sit next
# to the binary (or in $(PREFIX)/share/windfall), because that is where windfall looks for it.

PREFIX ?= $(HOME)/.local
BINDIR ?= $(PREFIX)/bin
BUNDLE := windfall_WindfallRecall.bundle
VERSION := $(shell sed -n 's/.*static let version = "\(.*\)"/\1/p' Sources/WindfallCLI/Usage.swift)
DISTNAME := windfall-$(VERSION)-$(shell uname -m)

.PHONY: build lab test eval suites sandbox e2e install uninstall dist

build:
	swift build -c release --product windfall
	swift build -c release --product windfall-optimize
	swift build -c release --product windfall-vm-canary

lab:
	swift build -c release --product windfall-lab

# The tests get a windfall home of their own with the outcome log on, never
# yours, and the run fails when a test writes into it.
test:
	sh tools/with-test-home.sh swift test

eval: build
	"$$(swift build -c release --show-bin-path)/windfall" eval

suites: build
	"$$(swift build -c release --show-bin-path)/windfall" suite all

sandbox: build
	"$$(swift build -c release --show-bin-path)/windfall" suite sandbox

# A debug build: the fake model the harnesses answer from exists only there.
e2e:
	swift build --product windfall
	python3 -I Tests/e2e/flow_e2e.py --bin "$$(swift build --show-bin-path)/windfall"
	python3 -I Tests/e2e/shell_e2e.py --bin "$$(swift build --show-bin-path)/windfall"

install: build
	@bin="$$(swift build -c release --show-bin-path)"; \
	mkdir -p "$(BINDIR)"; \
	install -m 755 "$$bin/windfall" "$(BINDIR)/windfall"; \
	install -m 755 "$$bin/windfall-vm-canary" "$(BINDIR)/windfall-vm-canary"; \
	rm -rf "$(BINDIR)/$(BUNDLE)"; \
	cp -R "$$bin/$(BUNDLE)" "$(BINDIR)/$(BUNDLE)"; \
	echo "installed $(BINDIR)/windfall and $(BINDIR)/$(BUNDLE)"; \
	echo "add this line to ~/.zshrc: eval \"\$$(windfall init zsh)\""

uninstall:
	rm -f "$(BINDIR)/windfall" "$(BINDIR)/windfall-vm-canary"
	rm -rf "$(BINDIR)/$(BUNDLE)"

# The release tarball the Homebrew formula downloads: one folder, $(DISTNAME)/,
# holding the binary, its recipe bundle and the licence files. The owner fields
# are fixed so the archive names no account, and the last line prints the
# sha256 the formula needs.
#
# dist builds the committed tree (HEAD), not the working folder, from a copy
# under $TMPDIR. RecipeStore and SuitePaths compile in their own source path
# (#filePath) to find the checkout, so a build inside your home folder would
# publish that path, and -file-prefix-map does not change #filePath. The copy's
# folder is named after the version and commit, so a rerun on the same commit
# writes the same files and a new commit gets a new folder. Build products stay
# in .build-dist here.
dist:
	@src="$${TMPDIR:-/tmp}/windfall-dist/$(VERSION)-$$(git rev-parse --short HEAD)"; \
	build="swift build -c release --package-path $$src --scratch-path $(CURDIR)/.build-dist"; \
	mkdir -p "$$src" dist || exit 1; \
	git archive HEAD | tar -x -C "$$src" || exit 1; \
	$$build --product windfall || exit 1; \
	bin="$$($$build --show-bin-path)"; \
	if strings -a "$$bin/windfall" | grep -q -e "$(CURDIR)" -e "$(HOME)/"; then \
		echo "dist: the binary holds a path in your home folder, not packing it" >&2; exit 1; \
	fi; \
	COPYFILE_DISABLE=1 tar -czf "dist/$(DISTNAME).tar.gz" \
		--uid 0 --gid 0 --uname root --gname wheel \
		-s ",^,$(DISTNAME)/," \
		-C "$$bin" windfall "$(BUNDLE)" \
		-C "$$src" LICENSE THIRD_PARTY_NOTICES.md || exit 1; \
	shasum -a 256 "dist/$(DISTNAME).tar.gz"
