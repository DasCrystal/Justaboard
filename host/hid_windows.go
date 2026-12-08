package main

import (
	"fmt"
	"log"
	"math"
	"runtime"
	"sync"
	"unsafe"
)

// Windows has no user-mode virtual HID device, so reports are decoded (reports.go) and injected:
// keyboard and mouse through SendInput, the pen as a synthetic Windows Ink pointer (Windows 10
// 1809 or later), mapped onto the primary display. Struct layouts are those of 64-bit Windows.

var (
	user32                            = systemDLL("user32.dll")
	procSendInput                     = user32.NewProc("SendInput")
	procGetSystemMetrics              = user32.NewProc("GetSystemMetrics")
	procCreateSyntheticPointerDevice  = user32.NewProc("CreateSyntheticPointerDevice")
	procInjectSyntheticPointerInput   = user32.NewProc("InjectSyntheticPointerInput")
	procDestroySyntheticPointerDevice = user32.NewProc("DestroySyntheticPointerDevice")
	procSetProcessDpiAwarenessContext = user32.NewProc("SetProcessDpiAwarenessContext")
	procSetProcessDPIAware            = user32.NewProc("SetProcessDPIAware")
)

const (
	inputMouse    = 0
	inputKeyboard = 1

	keyeventfExtendedKey = 0x1
	keyeventfKeyUp       = 0x2
	keyeventfScanCode    = 0x8

	mouseeventfMove       = 0x1
	mouseeventfLeftDown   = 0x2
	mouseeventfRightDown  = 0x8
	mouseeventfMiddleDown = 0x20
	mouseeventfWheel      = 0x800
	mouseeventfHWheel     = 0x1000
	wheelDelta            = 120

	ptPen                  = 3
	pointerFeedbackDefault = 1

	pointerFlagInRange      = 0x2
	pointerFlagInContact    = 0x4
	pointerFlagFirstButton  = 0x10
	pointerFlagSecondButton = 0x20
	pointerFlagDown         = 0x10000
	pointerFlagUpdate       = 0x20000
	pointerFlagUp           = 0x40000

	penFlagBarrel     = 0x1
	penFlagInverted   = 0x2
	penFlagEraser     = 0x4
	penMaskPressure   = 0x1
	penMaskTiltX      = 0x4
	penMaskTiltY      = 0x8
	winPenMaxPressure = 1024
)

type keybdInput struct {
	vk, scan    uint16
	flags, time uint32
	extra       uintptr
}

type keyboardInput struct { // INPUT with KEYBDINPUT
	typ uint32
	ki  keybdInput
	_   [8]byte // the union is as large as MOUSEINPUT
}

type mouseInput struct {
	dx, dy                 int32
	mouseData, flags, time uint32
	extra                  uintptr
}

type mouseInputEvent struct { // INPUT with MOUSEINPUT
	typ uint32
	mi  mouseInput
}

type point struct{ x, y int32 }

type pointerInfo struct {
	pointerType, pointerID, frameID, pointerFlags uint32
	sourceDevice, hwndTarget                      uintptr
	pixel, himetric, pixelRaw, himetricRaw        point
	time, historyCount                            uint32
	inputData                                     int32
	keyStates                                     uint32
	performanceCount                              uint64
	buttonChangeType                              uint32
}

type pointerPenInfo struct {
	info                                  pointerInfo
	penFlags, penMask, pressure, rotation uint32
	tiltX, tiltY                          int32
}

type pointerTypeInfo struct {
	typ uint32
	pen pointerPenInfo
	_   [24]byte // the union is as large as POINTER_TOUCH_INFO
}

// Fails to compile where the layouts above don't match Windows' (e.g. 32-bit).
var (
	_ = [1]byte{}[unsafe.Sizeof(keyboardInput{})-40]
	_ = [1]byte{}[unsafe.Sizeof(mouseInputEvent{})-40]
	_ = [1]byte{}[unsafe.Sizeof(pointerTypeInfo{})-152]
)

// Synthetic pointer devices are kept on the thread that made them; keep main on one thread.
func init() { runtime.LockOSThread() }

var dpiOnce sync.Once

// Pen positions are in physical pixels, which needs DPI awareness.
func setDPIAware() {
	if procSetProcessDpiAwarenessContext.Find() == nil {
		const perMonitorAwareV2 = ^uintptr(3) // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 (-4)
		if r, _, _ := procSetProcessDpiAwarenessContext.Call(perMonitorAwareV2); r != 0 {
			return
		}
	}
	procSetProcessDPIAware.Call()
}

type injector struct {
	t         reportTranslator
	penDevice uintptr // HSYNTHETICPOINTERDEVICE
	penFailed bool
	lastWarn  string
}

func createHID(name, uniq string, descriptor []byte) (hidDevice, error) {
	dpiOnce.Do(setDPIAware)
	w := &injector{}
	w.t.sink = w
	return w, nil
}

// input never fails: injection is refused while an elevated window has focus, which passes.
func (w *injector) input(report []byte) error {
	w.t.input(report)
	return nil
}

func (w *injector) Close() error {
	w.t.reset()
	if w.penDevice != 0 {
		procDestroySyntheticPointerDevice.Call(w.penDevice)
		w.penDevice = 0
	}
	return nil
}

// warn logs a failure once until a different one happens.
func (w *injector) warn(what string, err error) {
	msg := fmt.Sprintf("%s: %v", what, err)
	if msg != w.lastWarn {
		w.lastWarn = msg
		log.Print(msg)
	}
}

func (w *injector) key(usage uint8, down bool) {
	in := keyboardInput{typ: inputKeyboard}
	switch usage {
	case 0x48: // Pause has no single scan code
		in.ki.vk = 0x13
	case 0x53: // Num Lock shares its scan code with Pause
		in.ki.vk, in.ki.flags = 0x90, keyeventfExtendedKey
	default:
		sc := scanCodes[usage]
		if sc == 0 {
			return
		}
		in.ki.scan, in.ki.flags = sc&0xFF, keyeventfScanCode
		if sc>>8 == 0xE0 {
			in.ki.flags |= keyeventfExtendedKey
		}
	}
	if !down {
		in.ki.flags |= keyeventfKeyUp
	}
	if r, _, err := procSendInput.Call(1, uintptr(unsafe.Pointer(&in)), unsafe.Sizeof(in)); r == 0 {
		w.warn("keyboard input", err)
	}
}

func (w *injector) mouse(m mouseEvent) {
	var events []mouseInputEvent
	add := func(flags uint32, dx, dy int32, data int) {
		events = append(events, mouseInputEvent{typ: inputMouse,
			mi: mouseInput{dx: dx, dy: dy, mouseData: uint32(int32(data)), flags: flags}})
	}
	if m.dx != 0 || m.dy != 0 {
		add(mouseeventfMove, int32(m.dx), int32(m.dy), 0)
	}
	// Down flags are left, right, middle at 2, 8, 0x20; each up flag is twice its down flag.
	for i, down := range []uint32{mouseeventfLeftDown, mouseeventfRightDown, mouseeventfMiddleDown} {
		if bit := uint8(1) << i; m.pressed&bit != 0 {
			add(down, 0, 0, 0)
		} else if m.released&bit != 0 {
			add(down*2, 0, 0, 0)
		}
	}
	if m.wheel != 0 {
		add(mouseeventfWheel, 0, 0, m.wheel*wheelDelta)
	}
	if m.pan != 0 {
		add(mouseeventfHWheel, 0, 0, m.pan*wheelDelta)
	}
	if len(events) == 0 {
		return
	}
	if r, _, err := procSendInput.Call(uintptr(len(events)), uintptr(unsafe.Pointer(&events[0])), unsafe.Sizeof(events[0])); r == 0 {
		w.warn("mouse input", err)
	}
}

func (w *injector) pen(prev, next penState) {
	if w.penDevice == 0 {
		if w.penFailed || !next.inRange {
			return
		}
		if err := procCreateSyntheticPointerDevice.Find(); err != nil {
			w.penFailed = true
			log.Printf("pen input needs Windows 10 1809 or later: %v", err)
			return
		}
		r, _, err := procCreateSyntheticPointerDevice.Call(ptPen, 1, pointerFeedbackDefault)
		if r == 0 {
			w.penFailed = true
			log.Printf("creating the pen device: %v", err)
			return
		}
		w.penDevice = r
	}

	var flags, penFlags uint32
	switch {
	case !next.inRange:
		flags = pointerFlagUpdate
	case next.contact && !prev.contact:
		flags = pointerFlagInRange | pointerFlagInContact | pointerFlagDown
	case next.contact:
		flags = pointerFlagInRange | pointerFlagInContact | pointerFlagUpdate
	case prev.contact:
		flags = pointerFlagInRange | pointerFlagUp
	default:
		flags = pointerFlagInRange | pointerFlagUpdate
	}
	if next.contact {
		flags |= pointerFlagFirstButton
	}
	if next.inRange && next.barrel {
		flags |= pointerFlagSecondButton
		penFlags |= penFlagBarrel
	}
	if next.inRange && next.inverted {
		penFlags |= penFlagInverted
		if next.contact {
			penFlags |= penFlagEraser
		}
	}

	width, _, _ := procGetSystemMetrics.Call(0)  // SM_CXSCREEN
	height, _, _ := procGetSystemMetrics.Call(1) // SM_CYSCREEN
	pos := point{
		int32(math.Round(next.x * float64(max(int(width), 1)-1))),
		int32(math.Round(next.y * float64(max(int(height), 1)-1))),
	}
	info := pointerTypeInfo{typ: ptPen, pen: pointerPenInfo{
		info:     pointerInfo{pointerType: ptPen, pointerFlags: flags, pixel: pos, pixelRaw: pos},
		penFlags: penFlags,
		penMask:  penMaskPressure | penMaskTiltX | penMaskTiltY,
		pressure: uint32(math.Round(next.pressure * winPenMaxPressure)),
		tiltX:    int32(next.tiltX),
		tiltY:    int32(next.tiltY),
	}}
	if r, _, err := procInjectSyntheticPointerInput.Call(w.penDevice, uintptr(unsafe.Pointer(&info)), 1); r == 0 {
		w.warn("pen input", err)
	}
}

// scanCodes maps keyboard usages to set 1 scan codes, 0xE0xx for extended keys.
var scanCodes = [256]uint16{
	0x04: 0x1E, 0x05: 0x30, 0x06: 0x2E, 0x07: 0x20, 0x08: 0x12, 0x09: 0x21, 0x0A: 0x22, 0x0B: 0x23, // A-H
	0x0C: 0x17, 0x0D: 0x24, 0x0E: 0x25, 0x0F: 0x26, 0x10: 0x32, 0x11: 0x31, 0x12: 0x18, 0x13: 0x19, // I-P
	0x14: 0x10, 0x15: 0x13, 0x16: 0x1F, 0x17: 0x14, 0x18: 0x16, 0x19: 0x2F, 0x1A: 0x11, 0x1B: 0x2D, // Q-X
	0x1C: 0x15, 0x1D: 0x2C, // Y, Z
	0x1E: 0x02, 0x1F: 0x03, 0x20: 0x04, 0x21: 0x05, 0x22: 0x06, 0x23: 0x07, 0x24: 0x08, 0x25: 0x09, // 1-8
	0x26: 0x0A, 0x27: 0x0B, // 9, 0
	0x28: 0x1C, 0x29: 0x01, 0x2A: 0x0E, 0x2B: 0x0F, 0x2C: 0x39, // Enter, Esc, Backspace, Tab, Space
	0x2D: 0x0C, 0x2E: 0x0D, 0x2F: 0x1A, 0x30: 0x1B, 0x31: 0x2B, 0x32: 0x2B, // - = [ ] \ #
	0x33: 0x27, 0x34: 0x28, 0x35: 0x29, 0x36: 0x33, 0x37: 0x34, 0x38: 0x35, 0x39: 0x3A, // ; ' ` , . / Caps
	0x3A: 0x3B, 0x3B: 0x3C, 0x3C: 0x3D, 0x3D: 0x3E, 0x3E: 0x3F, 0x3F: 0x40, // F1-F6
	0x40: 0x41, 0x41: 0x42, 0x42: 0x43, 0x43: 0x44, 0x44: 0x57, 0x45: 0x58, // F7-F12
	0x46: 0xE037, 0x47: 0x46, // Print Screen, Scroll Lock
	0x49: 0xE052, 0x4A: 0xE047, 0x4B: 0xE049, 0x4C: 0xE053, 0x4D: 0xE04F, 0x4E: 0xE051, // Ins Home PgUp Del End PgDn
	0x4F: 0xE04D, 0x50: 0xE04B, 0x51: 0xE050, 0x52: 0xE048, // Right Left Down Up
	0x54: 0xE035, 0x55: 0x37, 0x56: 0x4A, 0x57: 0x4E, 0x58: 0xE01C, // keypad / * - + Enter
	0x59: 0x4F, 0x5A: 0x50, 0x5B: 0x51, 0x5C: 0x4B, 0x5D: 0x4C, 0x5E: 0x4D, // keypad 1-6
	0x5F: 0x47, 0x60: 0x48, 0x61: 0x49, 0x62: 0x52, 0x63: 0x53, // keypad 7-9, 0, .
	0x64: 0x56, 0x65: 0xE05D, // non-US \, Menu
	0xE0: 0x1D, 0xE1: 0x2A, 0xE2: 0x38, 0xE3: 0xE05B, // left Ctrl Shift Alt Win
	0xE4: 0xE01D, 0xE5: 0x36, 0xE6: 0xE038, 0xE7: 0xE05C, // right Ctrl Shift Alt Win
}
