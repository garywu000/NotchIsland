#!/bin/bash
# Spike A route 2: load mrprobe.dylib into /usr/bin/perl and call it.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$DIR/../../.build/spikes"; mkdir -p "$OUT"
clang -dynamiclib -fobjc-arc -framework Foundation -framework AppKit "$DIR/mrprobe.m" -o "$OUT/mrprobe.dylib"
/usr/bin/perl -e 'use DynaLoader; my $h = DynaLoader::dl_load_file($ARGV[0]) or die "load failed: ".DynaLoader::dl_error();
  my $s = DynaLoader::dl_find_symbol($h, "mr_probe") or die "no symbol"; DynaLoader::dl_install_xsub("main::probe", $s); probe();' "$OUT/mrprobe.dylib"
