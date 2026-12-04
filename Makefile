.PHONY: build test app install run dmg spike-rebuild spike-nowplaying spike-menubar spike-press spike-keys spike-keys-swallow spike-focus clean

LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
SPIKE_APP := dist/NotchIslandSpikeLab.app
OUT := $(CURDIR)/docs/spikes/out
# Runs the SpikeLab app as its own process (so the Accessibility grant belongs to it) and shows its output.
define run_spike
	mkdir -p "$(OUT)"; rm -f "$(OUT)/$(1).txt"
	open -W --stdout "$(OUT)/$(1).txt" --stderr "$(OUT)/$(1).txt" $(SPIKE_APP) --args $(2)
	cat "$(OUT)/$(1).txt"
endef

build:
	swift build

test:
	swift test $(if $(BUILD_SCRATCH_PATH),--scratch-path "$(BUILD_SCRATCH_PATH)")

app:
	scripts/bundle.sh NotchIslandApp NotchIsland dev.notchisland.app

# A drag-to-Applications disk image for GitHub Releases: make dmg VERSION=0.1.0
dmg:
	scripts/make-dmg.sh "$(VERSION)"

run: app
	open dist/NotchIsland.app

# The spike app is built once on purpose: rebuilding an ad-hoc signed app makes macOS
# forget its Accessibility grant. Use `make spike-rebuild` after changing SpikeLab (then re-grant).
$(SPIKE_APP):
	CONFIG=debug scripts/bundle.sh SpikeLab NotchIslandSpikeLab dev.notchisland.spikelab

spike-rebuild:
	CONFIG=debug scripts/bundle.sh SpikeLab NotchIslandSpikeLab dev.notchisland.spikelab

spike-nowplaying:
	swift run SpikeLab nowplaying
	spikes/mediaremote-perl/run.sh

spike-menubar: $(SPIKE_APP)
	$(call run_spike,menubar,menubar)

# Opens the real menu of the one status item matching ITEM, e.g. make spike-press ITEM=WeChat
# ITEM reaches the app through the environment as data, never as shell source.
export ITEM
spike-press: $(SPIKE_APP)
	$(call run_spike,press,menubar-press "$$ITEM")

spike-keys: $(SPIKE_APP)
	$(call run_spike,keys,keys)

spike-keys-swallow: $(SPIKE_APP)
	$(call run_spike,keys-swallow,keys-swallow)

spike-focus:
	swift run SpikeLab focus

clean:
	rm -rf .build dist

# Copy the signed app into /Applications and restart it there (keeps Launch at login pointing at a stable path).
install: app
	-pkill -x NotchIsland
	ditto dist/NotchIsland.app /Applications/NotchIsland.app
	# Siri, Spotlight and Shortcuts read one registered copy per bundle ID: drop the build copy's registration
	# (it would otherwise shadow the installed app) and re-register the installed one.
	-$(LSREGISTER) -u "$(CURDIR)/dist/NotchIsland.app"
	$(LSREGISTER) -f /Applications/NotchIsland.app
	open /Applications/NotchIsland.app
