package main

// Decoding of the app's input reports into key, mouse and pen events, for hosts that inject input
// instead of creating a HID device from the descriptor (Windows). It therefore relies on the
// fixed layouts in HidReportDescriptor.kt:
//
//	1 Keyboard: modifiers, reserved, 6 keycodes
//	2 Mouse:    buttons, dx(i16), dy(i16), wheel(i8), pan(i8)
//	3 Pen:      bits[tip, barrel, invert, eraser, barrel2, inRange], x(u16), y(u16),
//	            pressure(u16), tiltX(i8), tiltY(i8)

const (
	reportKeyboard = 1
	reportMouse    = 2
	reportPen      = 3

	penMaxXY       = 32767
	penMaxPressure = 4095
)

// inputSink receives decoded events.
type inputSink interface {
	// key presses or releases a keyboard usage (page 0x07); modifiers are 0xE0-0xE7.
	key(usage uint8, down bool)
	mouse(m mouseEvent)
	// pen moves the pen from prev to next. Contact only changes while in range.
	pen(prev, next penState)
}

type mouseEvent struct {
	dx, dy, wheel, pan int
	pressed, released  uint8 // button bits: 1 left, 2 right, 4 middle
}

type penState struct {
	inRange, contact bool
	x, y             float64 // 0-1 across the surface
	pressure         float64 // 0-1, only in contact
	tiltX, tiltY     int     // degrees, positive toward +x and +y
	barrel, inverted bool    // inverted: the eraser end
}

// reportTranslator turns reports into the changes they make to the held keys, buttons and pen.
type reportTranslator struct {
	sink    inputSink
	mods    uint8
	keys    []uint8
	buttons uint8
	pen     penState
}

// input handles one report, report ID first. Unknown or short reports are ignored.
func (t *reportTranslator) input(r []byte) {
	if len(r) < 1 {
		return
	}
	id, body := r[0], r[1:]
	switch {
	case id == reportKeyboard && len(body) >= 8:
		t.keyboard(body)
	case id == reportMouse && len(body) >= 7:
		t.mouse(body)
	case id == reportPen && len(body) >= 9:
		t.penReport(body)
	}
}

// reset releases every key and button and takes the pen out of range.
func (t *reportTranslator) reset() {
	t.keyboard(make([]byte, 8))
	t.mouse(make([]byte, 7))
	t.penReport(make([]byte, 9))
}

func (t *reportTranslator) keyboard(b []byte) {
	var keys []uint8
	for _, k := range b[2:8] {
		if k > 3 && !contains(keys, k) { // 0-3 are "no key" and error codes
			keys = append(keys, k)
		}
	}
	// Keys are released before modifiers change and pressed after, so Ctrl+Z is Ctrl down, Z down,
	// Z up, Ctrl up even when both change in one report.
	for _, k := range t.keys {
		if !contains(keys, k) {
			t.sink.key(k, false)
		}
	}
	mods := b[0]
	for i := range 8 {
		if bit := uint8(1) << i; (mods^t.mods)&bit != 0 {
			t.sink.key(0xE0+uint8(i), mods&bit != 0)
		}
	}
	for _, k := range keys {
		if !contains(t.keys, k) {
			t.sink.key(k, true)
		}
	}
	t.mods, t.keys = mods, keys
}

func (t *reportTranslator) mouse(b []byte) {
	buttons := b[0] & 7
	m := mouseEvent{
		dx:       int(int16(uint16(b[1]) | uint16(b[2])<<8)),
		dy:       int(int16(uint16(b[3]) | uint16(b[4])<<8)),
		wheel:    int(int8(b[5])),
		pan:      int(int8(b[6])),
		pressed:  buttons &^ t.buttons,
		released: t.buttons &^ buttons,
	}
	t.buttons = buttons
	if m != (mouseEvent{}) {
		t.sink.mouse(m)
	}
}

func (t *reportTranslator) penReport(b []byte) {
	bits := b[0]
	next := penState{
		inRange:  bits&0x20 != 0,
		contact:  bits&0x09 != 0, // tip or eraser
		x:        float64(uint16(b[1])|uint16(b[2])<<8) / penMaxXY,
		y:        float64(uint16(b[3])|uint16(b[4])<<8) / penMaxXY,
		pressure: float64(uint16(b[5])|uint16(b[6])<<8) / penMaxPressure,
		tiltX:    int(int8(b[7])),
		tiltY:    int(int8(b[8])),
		barrel:   bits&0x02 != 0,
		inverted: bits&0x0C != 0,
	}
	prev := t.pen
	if !next.inRange {
		if !prev.inRange {
			return
		}
		// Leave where the pen was, lifting it first if it is still down.
		if prev.contact {
			up := prev
			up.contact, up.pressure = false, 0
			t.sink.pen(prev, up)
			prev = up
		}
		next = penState{x: prev.x, y: prev.y}
	}
	next.x, next.y = min(next.x, 1), min(next.y, 1)
	next.pressure = min(next.pressure, 1)
	if !next.contact {
		next.pressure = 0
	}
	t.pen = next
	t.sink.pen(prev, next)
}

func contains(s []uint8, v uint8) bool {
	for _, x := range s {
		if x == v {
			return true
		}
	}
	return false
}
