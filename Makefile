.PHONY: build test app run spike-app spike-nowplaying spike-menubar spike-keys spike-focus clean

build:
	swift build

test:
	swift test

app:
	scripts/bundle.sh NotchIslandApp NotchIsland dev.notchisland.app

run: app
	open dist/NotchIsland.app

# Milestone 0 spikes. The menu bar and key spikes need permissions, so they run as
# their own app ("NotchIsland SpikeLab"); grant it Accessibility when asked.
spike-app:
	CONFIG=debug scripts/bundle.sh SpikeLab "NotchIsland SpikeLab" dev.notchisland.spikelab

spike-nowplaying:
	swift run SpikeLab nowplaying
	spikes/mediaremote-perl/run.sh

spike-menubar: dist/NotchIsland\ SpikeLab.app
	open -W --stdout "$(CURDIR)/docs/spikes/out/menubar.txt" --stderr "$(CURDIR)/docs/spikes/out/menubar.txt" "dist/NotchIsland SpikeLab.app" --args menubar || true
	cat docs/spikes/out/menubar.txt

spike-keys: dist/NotchIsland\ SpikeLab.app
	open -W --stdout "$(CURDIR)/docs/spikes/out/keys.txt" "dist/NotchIsland SpikeLab.app" --args keys || true
	cat docs/spikes/out/keys.txt

# Built once on purpose: rebuilding an ad-hoc signed app loses its Accessibility grant.
dist/NotchIsland\ SpikeLab.app:
	mkdir -p docs/spikes/out
	CONFIG=debug scripts/bundle.sh SpikeLab "NotchIsland SpikeLab" dev.notchisland.spikelab

spike-focus:
	swift run SpikeLab focus

clean:
	rm -rf .build dist
