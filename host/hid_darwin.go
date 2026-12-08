package main

/*
#cgo LDFLAGS: -framework ApplicationServices -framework CoreGraphics -framework CoreFoundation
#include <ApplicationServices/ApplicationServices.h>

static void jb_post(CGEventRef e) {
	CGEventPost(kCGHIDEventTap, e);
	CFRelease(e);
}

static CGPoint jb_cursor(void) {
	CGEventRef e = CGEventCreate(NULL);
	CGPoint p = CGEventGetLocation(e);
	CFRelease(e);
	return p;
}

static CGRect jb_main_display(void) { return CGDisplayBounds(CGMainDisplayID()); }

// jb_contains reports whether p is on any active display.
static int jb_contains(CGPoint p) {
	CGDirectDisplayID ids[16];
	uint32_t n = 0;
	if (CGGetActiveDisplayList(16, ids, &n) != kCGErrorSuccess) return 1;
	for (uint32_t i = 0; i < n; i++) if (CGRectContainsPoint(CGDisplayBounds(ids[i]), p)) return 1;
	return 0;
}

static void jb_key(CGKeyCode code, int down, CGEventFlags flags) {
	CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, down);
	CGEventSetFlags(e, flags);
	jb_post(e);
}

static void jb_mouse(CGEventType type, CGPoint p, CGMouseButton button, int64_t clicks,
                     int64_t dx, int64_t dy, CGEventFlags flags) {
	CGEventRef e = CGEventCreateMouseEvent(NULL, type, p, button);
	CGEventSetIntegerValueField(e, kCGMouseEventClickState, clicks);
	CGEventSetIntegerValueField(e, kCGMouseEventDeltaX, dx);
	CGEventSetIntegerValueField(e, kCGMouseEventDeltaY, dy);
	CGEventSetFlags(e, flags);
	jb_post(e);
}

static void jb_scroll(int32_t wheel, int32_t pan) {
	jb_post(CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 2, wheel, pan));
}

// Pointer types and capabilities from IOKit's NX_TABLET_* constants.
static void jb_proximity(int enter, int eraser) {
	CGEventRef e = CGEventCreate(NULL);
	CGEventSetType(e, kCGEventTabletProximity);
	CGEventSetIntegerValueField(e, kCGTabletProximityEventEnterProximity, enter);
	CGEventSetIntegerValueField(e, kCGTabletProximityEventPointerType, eraser ? 3 : 1);
	CGEventSetIntegerValueField(e, kCGTabletProximityEventDeviceID, 1);
	CGEventSetIntegerValueField(e, kCGTabletProximityEventPointerID, 1);
	CGEventSetIntegerValueField(e, kCGTabletProximityEventSystemTabletID, 1);
	CGEventSetIntegerValueField(e, kCGTabletProximityEventCapabilityMask, 0x05C7);
	jb_post(e);
}

static void jb_pen(CGEventType type, CGPoint p, CGMouseButton button, double pressure,
                   double tiltX, double tiltY, CGEventFlags flags) {
	CGEventRef e = CGEventCreateMouseEvent(NULL, type, p, button);
	CGEventSetIntegerValueField(e, kCGMouseEventSubtype, kCGEventMouseSubtypeTabletPoint);
	CGEventSetDoubleValueField(e, kCGMouseEventPressure, pressure);
	CGEventSetDoubleValueField(e, kCGTabletEventPointPressure, pressure);
	CGEventSetDoubleValueField(e, kCGTabletEventTiltX, tiltX);
	CGEventSetDoubleValueField(e, kCGTabletEventTiltY, tiltY);
	CGEventSetIntegerValueField(e, kCGTabletEventDeviceID, 1);
	CGEventSetFlags(e, flags);
	jb_post(e);
}

static int jb_trusted(void) { return AXIsProcessTrusted(); }

static void jb_request(void) {
	const void *keys[] = {kAXTrustedCheckOptionPrompt};
	const void *values[] = {kCFBooleanTrue};
	CFDictionaryRef d = CFDictionaryCreate(NULL, keys, values, 1, &kCFTypeDictionaryKeyCallBacks,
	                                       &kCFTypeDictionaryValueCallBacks);
	AXIsProcessTrustedWithOptions(d);
	CFRelease(d);
}
*/
import "C"

import (
	"log"
	"math"
	"time"
)

// macOS has no user-space virtual HID device for unentitled apps, so reports are decoded
// (reports.go) and posted as Quartz events: keys, mouse, and tablet events with pressure and
// tilt for the pen, mapped onto the main display. Posting needs the Accessibility permission,
// which the desktop app's setup wizard asks for.

func checkSetup() map[string]bool { return map[string]bool{"accessibility": C.jb_trusted() != 0} }

func requestAccess() { C.jb_request() }

type injector struct {
	t       reportTranslator
	flags   C.CGEventFlags
	buttons uint8 // mouse buttons held

	// Click counting, so double clicks register.
	lastDown   time.Time
	lastButton uint8
	lastPos    C.CGPoint
	clicks     int64

	penPos    C.CGPoint
	penBarrel bool
}

func createHID(name, uniq string, descriptor []byte) (hidDevice, error) {
	if C.jb_trusted() == 0 {
		log.Print("input needs the Accessibility permission (see the setup wizard)")
	}
	w := &injector{}
	w.t.sink = w
	return w, nil
}

func (w *injector) input(report []byte) error {
	w.t.input(report)
	return nil
}

func (w *injector) Close() error {
	w.t.reset()
	return nil
}

var modifierFlags = map[uint8]C.CGEventFlags{
	0xE0: C.kCGEventFlagMaskControl, 0xE4: C.kCGEventFlagMaskControl,
	0xE1: C.kCGEventFlagMaskShift, 0xE5: C.kCGEventFlagMaskShift,
	0xE2: C.kCGEventFlagMaskAlternate, 0xE6: C.kCGEventFlagMaskAlternate,
	0xE3: C.kCGEventFlagMaskCommand, 0xE7: C.kCGEventFlagMaskCommand,
}

func (w *injector) key(usage uint8, down bool) {
	if f, ok := modifierFlags[usage]; ok {
		if down {
			w.flags |= f
		} else {
			w.flags &^= f
		}
	}
	code, ok := keyCodes[usage]
	if !ok {
		return
	}
	C.jb_key(C.CGKeyCode(code), boolInt(down), w.flags)
}

var mouseButtons = [3]struct {
	button   C.CGMouseButton
	down, up C.CGEventType
	drag     C.CGEventType
}{
	{C.kCGMouseButtonLeft, C.kCGEventLeftMouseDown, C.kCGEventLeftMouseUp, C.kCGEventLeftMouseDragged},
	{C.kCGMouseButtonRight, C.kCGEventRightMouseDown, C.kCGEventRightMouseUp, C.kCGEventRightMouseDragged},
	{C.kCGMouseButtonCenter, C.kCGEventOtherMouseDown, C.kCGEventOtherMouseUp, C.kCGEventOtherMouseDragged},
}

func (w *injector) mouse(m mouseEvent) {
	pos := C.jb_cursor()
	if m.dx != 0 || m.dy != 0 {
		next := C.CGPoint{x: pos.x + C.CGFloat(m.dx), y: pos.y + C.CGFloat(m.dy)}
		// Stay on screen: try each axis alone at a display edge.
		if C.jb_contains(next) == 0 {
			if p := (C.CGPoint{x: next.x, y: pos.y}); C.jb_contains(p) != 0 {
				next = p
			} else if p := (C.CGPoint{x: pos.x, y: next.y}); C.jb_contains(p) != 0 {
				next = p
			} else {
				next = pos
			}
		}
		pos = next
		typ, button := C.CGEventType(C.kCGEventMouseMoved), C.CGMouseButton(C.kCGMouseButtonLeft)
		for i, b := range mouseButtons {
			if w.buttons&(1<<i) != 0 {
				typ, button = b.drag, b.button
				break
			}
		}
		C.jb_mouse(typ, pos, button, 0, C.int64_t(m.dx), C.int64_t(m.dy), w.flags)
	}
	for i, b := range mouseButtons {
		bit := uint8(1) << i
		switch {
		case m.pressed&bit != 0:
			w.buttons |= bit
			now := time.Now()
			if bit == w.lastButton && now.Sub(w.lastDown) < 500*time.Millisecond &&
				math.Abs(float64(pos.x-w.lastPos.x)) < 5 && math.Abs(float64(pos.y-w.lastPos.y)) < 5 {
				w.clicks++
			} else {
				w.clicks = 1
			}
			w.lastDown, w.lastButton, w.lastPos = now, bit, pos
			C.jb_mouse(b.down, pos, b.button, C.int64_t(w.clicks), 0, 0, w.flags)
		case m.released&bit != 0:
			w.buttons &^= bit
			C.jb_mouse(b.up, pos, b.button, C.int64_t(w.clicks), 0, 0, w.flags)
		}
	}
	if m.wheel != 0 || m.pan != 0 {
		// Quartz scrolls left for positive horizontal values; HID pans right.
		C.jb_scroll(C.int32_t(m.wheel), C.int32_t(-m.pan))
	}
}

func (w *injector) pen(prev, next penState) {
	if next.inRange && !prev.inRange {
		C.jb_proximity(1, boolInt(next.inverted))
	}
	if next.inRange {
		d := C.jb_main_display()
		w.penPos = C.CGPoint{
			x: d.origin.x + C.CGFloat(next.x)*d.size.width,
			y: d.origin.y + C.CGFloat(next.y)*d.size.height,
		}
	}
	tiltX, tiltY := C.double(float64(next.tiltX)/90), C.double(float64(next.tiltY)/90)
	left := C.CGMouseButton(C.kCGMouseButtonLeft)
	var typ C.CGEventType
	switch {
	case next.contact && !prev.contact:
		typ = C.kCGEventLeftMouseDown
	case next.contact:
		typ = C.kCGEventLeftMouseDragged
	case prev.contact:
		typ = C.kCGEventLeftMouseUp
	default:
		typ = C.kCGEventMouseMoved
	}
	if next.inRange || prev.contact {
		C.jb_pen(typ, w.penPos, left, C.double(next.pressure), tiltX, tiltY, w.flags)
	}
	// The barrel button acts as a right click, as with most tablets.
	if barrel := next.inRange && next.barrel; barrel != w.penBarrel {
		w.penBarrel = barrel
		typ := C.CGEventType(C.kCGEventRightMouseUp)
		if barrel {
			typ = C.kCGEventRightMouseDown
		}
		C.jb_mouse(typ, w.penPos, C.kCGMouseButtonRight, 1, 0, 0, w.flags)
	}
	if !next.inRange && prev.inRange {
		C.jb_proximity(0, boolInt(prev.inverted))
	}
}

// keyCodes maps keyboard usages to macOS virtual key codes (kVK_*). Keys PC keyboards have and
// Macs don't follow Apple's convention: Print Screen, Scroll Lock, Pause are F13-F15, Insert is
// Help and Num Lock is Clear.
var keyCodes = map[uint8]uint16{
	0x04: 0x00, 0x05: 0x0B, 0x06: 0x08, 0x07: 0x02, 0x08: 0x0E, 0x09: 0x03, 0x0A: 0x05, 0x0B: 0x04, // A-H
	0x0C: 0x22, 0x0D: 0x26, 0x0E: 0x28, 0x0F: 0x25, 0x10: 0x2E, 0x11: 0x2D, 0x12: 0x1F, 0x13: 0x23, // I-P
	0x14: 0x0C, 0x15: 0x0F, 0x16: 0x01, 0x17: 0x11, 0x18: 0x20, 0x19: 0x09, 0x1A: 0x0D, 0x1B: 0x07, // Q-X
	0x1C: 0x10, 0x1D: 0x06, // Y, Z
	0x1E: 0x12, 0x1F: 0x13, 0x20: 0x14, 0x21: 0x15, 0x22: 0x17, 0x23: 0x16, 0x24: 0x1A, 0x25: 0x1C, // 1-8
	0x26: 0x19, 0x27: 0x1D, // 9, 0
	0x28: 0x24, 0x29: 0x35, 0x2A: 0x33, 0x2B: 0x30, 0x2C: 0x31, // Return, Esc, Backspace, Tab, Space
	0x2D: 0x1B, 0x2E: 0x18, 0x2F: 0x21, 0x30: 0x1E, 0x31: 0x2A, 0x32: 0x2A, // - = [ ] \ #
	0x33: 0x29, 0x34: 0x27, 0x35: 0x32, 0x36: 0x2B, 0x37: 0x2F, 0x38: 0x2C, 0x39: 0x39, // ; ' ` , . / Caps
	0x3A: 0x7A, 0x3B: 0x78, 0x3C: 0x63, 0x3D: 0x76, 0x3E: 0x60, 0x3F: 0x61, // F1-F6
	0x40: 0x62, 0x41: 0x64, 0x42: 0x65, 0x43: 0x6D, 0x44: 0x67, 0x45: 0x6F, // F7-F12
	0x46: 0x69, 0x47: 0x6B, 0x48: 0x71, 0x49: 0x72, // Print Screen, Scroll Lock, Pause, Insert
	0x4A: 0x73, 0x4B: 0x74, 0x4C: 0x75, 0x4D: 0x77, 0x4E: 0x79, // Home PgUp Del End PgDn
	0x4F: 0x7C, 0x50: 0x7B, 0x51: 0x7D, 0x52: 0x7E, // Right Left Down Up
	0x53: 0x47, 0x54: 0x4B, 0x55: 0x43, 0x56: 0x4E, 0x57: 0x45, 0x58: 0x4C, // Num Lock, keypad / * - + Enter
	0x59: 0x53, 0x5A: 0x54, 0x5B: 0x55, 0x5C: 0x56, 0x5D: 0x57, 0x5E: 0x58, // keypad 1-6
	0x5F: 0x59, 0x60: 0x5B, 0x61: 0x5C, 0x62: 0x52, 0x63: 0x41, // keypad 7-9, 0, .
	0x64: 0x0A,                                     // non-US \
	0xE0: 0x3B, 0xE1: 0x38, 0xE2: 0x3A, 0xE3: 0x37, // left Control Shift Option Command
	0xE4: 0x3E, 0xE5: 0x3C, 0xE6: 0x3D, 0xE7: 0x36, // right Control Shift Option Command
}
