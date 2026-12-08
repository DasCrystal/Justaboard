package main

import (
	"encoding/binary"
	"os"
)

// Kernel uhid: a HID device backed by this process, removed when the file is closed.
// Layouts from include/uapi/linux/uhid.h; struct uhid_event is packed.

const (
	uhidCreate2        = 11
	uhidInput2         = 12
	uhidGetReport      = 9
	uhidGetReportReply = 10
	uhidSetReport      = 13
	uhidSetReportReply = 14
	uhidEventSize      = 4 + 4372
	busUSB             = 3
	errnoEIO           = 5
)

func createHID(name, uniq string, descriptor []byte) (hidDevice, error) {
	d, err := createUhid(name, uniq, 0x1209, 0x0001, descriptor)
	if err != nil {
		return nil, err // not a typed nil, so callers can compare with nil
	}
	return d, nil
}

type uhidDevice struct {
	f *os.File
}

func createUhid(name, uniq string, vendor, product uint32, descriptor []byte) (*uhidDevice, error) {
	f, err := os.OpenFile("/dev/uhid", os.O_RDWR, 0)
	if err != nil {
		return nil, err
	}
	ev := make([]byte, uhidEventSize)
	binary.LittleEndian.PutUint32(ev[0:], uhidCreate2)
	copy(ev[4:4+127], name)
	copy(ev[132:132+63], "justaboard-usb")
	copy(ev[196:196+63], uniq)
	binary.LittleEndian.PutUint16(ev[260:], uint16(len(descriptor)))
	binary.LittleEndian.PutUint16(ev[262:], busUSB)
	binary.LittleEndian.PutUint32(ev[264:], vendor)
	binary.LittleEndian.PutUint32(ev[268:], product)
	binary.LittleEndian.PutUint32(ev[272:], 0x0100)
	copy(ev[280:], descriptor)
	if _, err := f.Write(ev); err != nil {
		f.Close()
		return nil, err
	}
	u := &uhidDevice{f}
	go u.drain()
	return u, nil
}

// drain consumes events from the kernel. Get/set report requests are refused right away,
// since an unanswered one blocks the requesting driver for seconds.
func (u *uhidDevice) drain() {
	ev := make([]byte, uhidEventSize)
	for {
		n, err := u.f.Read(ev)
		if err != nil {
			return
		}
		if n < 8 {
			continue
		}
		var reply uint32
		switch binary.LittleEndian.Uint32(ev) {
		case uhidGetReport:
			reply = uhidGetReportReply
		case uhidSetReport:
			reply = uhidSetReportReply
		default:
			continue
		}
		r := make([]byte, 4+8)
		binary.LittleEndian.PutUint32(r[0:], reply)
		copy(r[4:8], ev[4:8]) // request id
		binary.LittleEndian.PutUint16(r[8:], errnoEIO)
		u.f.Write(r)
	}
}

// input sends one report, report ID first.
func (u *uhidDevice) input(report []byte) error {
	ev := make([]byte, 6+len(report))
	binary.LittleEndian.PutUint32(ev[0:], uhidInput2)
	binary.LittleEndian.PutUint16(ev[4:], uint16(len(report)))
	copy(ev[6:], report)
	_, err := u.f.Write(ev)
	return err
}

func (u *uhidDevice) Close() error { return u.f.Close() }
