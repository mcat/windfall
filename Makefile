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
#
# The recipe library ships as windfall_WindfallRecall.bundle. It must sit next
# to the binary (or in $(PREFIX)/share/windfall), because that is where windfall looks for it.

PREFIX ?= $(HOME)/.local
BINDIR ?= $(PREFIX)/bin
BUNDLE := windfall_WindfallRecall.bundle

.PHONY: build lab test eval suites sandbox e2e install uninstall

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
