//go:build !fortiva_nogpl

package config

// leftOutOfThisBuild is false for every input: the full build carries every
// door Android does. parity_nogpl_test.go has the iOS build's list.
func leftOutOfThisBuild(parityInput) bool { return false }
