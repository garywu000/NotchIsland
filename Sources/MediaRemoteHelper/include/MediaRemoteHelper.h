#pragma once
/// Entry point called from /usr/bin/perl (XSUB signature; arguments ignored). Streams Now Playing as
/// JSON lines on stdout and reads commands from stdin until stdin closes. Never returns normally.
void nih_run(void *a, void *b);
