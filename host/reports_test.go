package main

import (
	"fmt"
	"slices"
	"testing"
)

type recordSink struct{ events []string }

func (r *recordSink) key(usage uint8, down bool) {
	r.events = append(r.events, fmt.Sprintf("key %02x %v", usage, down))
}

func (r *recordSink) mouse(m mouseEvent) {
	r.events = append(r.events, fmt.Sprintf("mouse %+v", m))
}

func (r *recordSink) pen(prev, next penState) {
	r.events = append(r.events, fmt.Sprintf("pen range=%v contact=%v->%v x=%.2f p=%.2f",
		next.inRange, prev.contact, next.contact, next.x, next.pressure))
}

func translate(reports ...[]byte) []string {
	s := &recordSink{}
	t := &reportTranslator{sink: s}
	for _, r := range reports {
		t.input(r)
	}
	return s.events
}

func check(t *testing.T, got []string, want ...string) {
	t.Helper()
	if !slices.Equal(got, want) {
		t.Errorf("got\n  %q\nwant\n  %q", got, want)
	}
}

func TestKeyboardOrder(t *testing.T) {
	ctrlZ := []byte{1, 0x01, 0, 0x1D, 0, 0, 0, 0, 0}
	none := []byte{1, 0, 0, 0, 0, 0, 0, 0, 0}
	check(t, translate(ctrlZ, ctrlZ, none),
		"key e0 true", "key 1d true", "key 1d false", "key e0 false")
}

func TestKeyboardPartialRelease(t *testing.T) {
	ab := []byte{1, 0, 0, 0x04, 0x05, 0, 0, 0, 0}
	b := []byte{1, 0, 0, 0x05, 0, 0, 0, 0, 0}
	check(t, translate(ab, b), "key 04 true", "key 05 true", "key 04 false")
}

func TestMouse(t *testing.T) {
	check(t, translate(
		[]byte{2, 1, 0xFE, 0xFF, 3, 0, 0, 0},
		[]byte{2, 0, 0, 0, 0, 0, 0xFF, 1},
		[]byte{2, 0, 0, 0, 0, 0, 0, 0}, // no change
	),
		"mouse {dx:-2 dy:3 wheel:0 pan:0 pressed:1 released:0}",
		"mouse {dx:0 dy:0 wheel:-1 pan:1 pressed:0 released:1}",
	)
}

func pen(bits byte, x, p uint16) []byte {
	return []byte{3, bits, byte(x), byte(x >> 8), 0, 0, byte(p), byte(p >> 8), 0, 0}
}

func TestPenLeavesWhileDown(t *testing.T) {
	check(t, translate(pen(0x20, 0, 0), pen(0x21, 32767, 4095), pen(0, 0, 0)),
		"pen range=true contact=false->false x=0.00 p=0.00",
		"pen range=true contact=false->true x=1.00 p=1.00",
		"pen range=true contact=true->false x=1.00 p=0.00",
		"pen range=false contact=false->false x=1.00 p=0.00",
	)
}

func TestResetReleasesEverything(t *testing.T) {
	s := &recordSink{}
	tr := &reportTranslator{sink: s}
	tr.input([]byte{1, 0x02, 0, 0x04, 0, 0, 0, 0, 0})
	tr.input([]byte{2, 4, 0, 0, 0, 0, 0, 0})
	tr.input(pen(0x28, 100, 0))
	s.events = nil
	tr.reset()
	check(t, s.events,
		"key 04 false", "key e1 false",
		"mouse {dx:0 dy:0 wheel:0 pan:0 pressed:0 released:4}",
		"pen range=true contact=true->false x=0.00 p=0.00",
		"pen range=false contact=false->false x=0.00 p=0.00",
	)
	s.events = nil
	tr.reset()
	check(t, s.events)
}
