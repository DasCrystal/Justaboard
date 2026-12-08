//go:build !(windows && bundle)

package main

// launchUI starts the bundled desktop app; only the single-file Windows build has one.
func launchUI() bool { return false }
