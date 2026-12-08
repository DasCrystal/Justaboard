package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"unsafe"
)

// Minimal Linux usbfs access, enough for control and bulk transfers.

type usbDevice struct {
	bus, dev int
	vid, pid uint16
}

// key identifies the device while it stays plugged in. A replugged device gets a new address.
func (d usbDevice) key() string { return d.path() }

func (d usbDevice) path() string { return fmt.Sprintf("/dev/bus/usb/%03d/%03d", d.bus, d.dev) }

func (d usbDevice) String() string {
	return fmt.Sprintf("%03d/%03d %04x:%04x", d.bus, d.dev, d.vid, d.pid)
}

func listDevices() ([]usbDevice, error) {
	dirs, err := filepath.Glob("/sys/bus/usb/devices/*")
	if err != nil {
		return nil, err
	}
	var out []usbDevice
	for _, dir := range dirs {
		read := func(name string, base int) (uint64, bool) {
			b, err := os.ReadFile(filepath.Join(dir, name))
			if err != nil {
				return 0, false
			}
			v, err := strconv.ParseUint(strings.TrimSpace(string(b)), base, 16)
			return v, err == nil
		}
		// Interfaces ("1-1:1.0") have no idVendor and are skipped here.
		vid, ok1 := read("idVendor", 16)
		pid, ok2 := read("idProduct", 16)
		bus, ok3 := read("busnum", 10)
		dev, ok4 := read("devnum", 10)
		class, ok5 := read("bDeviceClass", 16)
		if ok1 && ok2 && ok3 && ok4 && ok5 && class != 9 { // hubs are skipped
			out = append(out, usbDevice{int(bus), int(dev), uint16(vid), uint16(pid)})
		}
	}
	return out, nil
}

type usbHandle struct {
	f    *os.File
	desc []byte // device descriptor followed by configuration descriptors
}

func openDevice(d usbDevice) (*usbHandle, error) {
	f, err := os.OpenFile(d.path(), os.O_RDWR, 0)
	if err != nil {
		return nil, err
	}
	desc := make([]byte, 4096)
	n, err := f.Read(desc)
	if err != nil {
		f.Close()
		return nil, err
	}
	return &usbHandle{f, desc[:n]}, nil
}

func (h *usbHandle) Close() error { return h.f.Close() }

func isTimeout(err error) bool { return errors.Is(err, syscall.ETIMEDOUT) }

// isGone reports whether a transfer failed because the device was unplugged.
func isGone(err error) bool { return errors.Is(err, syscall.ENODEV) }

const (
	ioctlControl          = 0xC0185500 // USBDEVFS_CONTROL, _IOWR('U', 0, struct usbdevfs_ctrltransfer)
	ioctlBulk             = 0xC0185502 // USBDEVFS_BULK, _IOWR('U', 2, struct usbdevfs_bulktransfer)
	ioctlClaimInterface   = 0x8004550F // USBDEVFS_CLAIMINTERFACE, _IOR('U', 15, unsigned int)
	ioctlReleaseInterface = 0x80045510 // USBDEVFS_RELEASEINTERFACE, _IOR('U', 16, unsigned int)
)

// Layouts match the kernel structs on 64-bit targets.
type ctrlTransfer struct {
	requestType uint8
	request     uint8
	value       uint16
	index       uint16
	length      uint16
	timeout     uint32
	data        unsafe.Pointer
}

type bulkTransfer struct {
	endpoint uint32
	length   uint32
	timeout  uint32
	data     unsafe.Pointer
}

func (h *usbHandle) ioctl(req uintptr, arg unsafe.Pointer) (int, error) {
	r, _, errno := syscall.Syscall(syscall.SYS_IOCTL, h.f.Fd(), req, uintptr(arg))
	if errno != 0 {
		return 0, errno
	}
	return int(r), nil
}

func dataPtr(b []byte) unsafe.Pointer {
	if len(b) == 0 {
		return nil
	}
	return unsafe.Pointer(&b[0])
}

func (h *usbHandle) control(requestType, request uint8, value, index uint16, data []byte, timeoutMs uint32) (int, error) {
	t := ctrlTransfer{requestType, request, value, index, uint16(len(data)), timeoutMs, dataPtr(data)}
	return h.ioctl(ioctlControl, unsafe.Pointer(&t))
}

func (h *usbHandle) bulk(endpoint uint8, data []byte, timeoutMs uint32) (int, error) {
	t := bulkTransfer{uint32(endpoint), uint32(len(data)), timeoutMs, dataPtr(data)}
	return h.ioctl(ioctlBulk, unsafe.Pointer(&t))
}

func (h *usbHandle) claim(iface uint32) error {
	_, err := h.ioctl(ioctlClaimInterface, unsafe.Pointer(&iface))
	return err
}

func (h *usbHandle) release(iface uint32) {
	h.ioctl(ioctlReleaseInterface, unsafe.Pointer(&iface))
}

// bulkEndpoints returns the bulk IN and OUT endpoints of interface iface, alternate setting 0.
func (h *usbHandle) bulkEndpoints(iface uint8) (in, out uint8, err error) {
	inIface := false
	for d := h.desc; len(d) >= 2 && int(d[0]) >= 2 && int(d[0]) <= len(d); d = d[d[0]:] {
		switch d[1] {
		case 4: // interface
			inIface = len(d) >= 4 && d[2] == iface && d[3] == 0
		case 5: // endpoint
			if inIface && len(d) >= 4 && d[3]&3 == 2 {
				if d[2]&0x80 != 0 {
					in = d[2]
				} else {
					out = d[2]
				}
			}
		}
	}
	if in == 0 || out == 0 {
		return 0, 0, errors.New("bulk endpoints not found")
	}
	return in, out, nil
}
