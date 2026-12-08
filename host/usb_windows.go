package main

import (
	"encoding/binary"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"syscall"
	"unsafe"
)

// USB access through UsbDk (https://github.com/daynix/UsbDk), a signed filter driver that hands a
// device over to this process ("redirection") without installing another driver for it. While
// redirected, Windows doesn't see the device; it returns when the handle is closed. The desktop
// app's setup wizard installs UsbDk.
//
// Redirecting takes a device away from Windows, so only likely Android devices are probed
// (mayProbe), unlike on Linux.

var (
	usbdk                      = loadUsbDk()
	procGetDevicesList         = usbdk.NewProc("UsbDk_GetDevicesList")
	procReleaseDevicesList     = usbdk.NewProc("UsbDk_ReleaseDevicesList")
	procGetConfigDescriptor    = usbdk.NewProc("UsbDk_GetConfigurationDescriptor")
	procReleaseConfigDescr     = usbdk.NewProc("UsbDk_ReleaseConfigurationDescriptor")
	procStartRedirect          = usbdk.NewProc("UsbDk_StartRedirect")
	procStopRedirect           = usbdk.NewProc("UsbDk_StopRedirect")
	procWritePipe              = usbdk.NewProc("UsbDk_WritePipe")
	procReadPipe               = usbdk.NewProc("UsbDk_ReadPipe")
	procAbortPipe              = usbdk.NewProc("UsbDk_AbortPipe")
	procGetRedirectorSysHandle = usbdk.NewProc("UsbDk_GetRedirectorSystemHandle")

	kernel32                = syscall.NewLazyDLL("kernel32.dll")
	procCreateEvent         = kernel32.NewProc("CreateEventW")
	procGetOverlappedResult = kernel32.NewProc("GetOverlappedResult")
)

// loadUsbDk finds UsbDkHelper.dll where the UsbDk installer puts it, never in the working
// directory.
func loadUsbDk() *syscall.LazyDLL {
	for _, dir := range []string{os.Getenv("ProgramW6432"), os.Getenv("ProgramFiles")} {
		p := filepath.Join(dir, "UsbDk Runtime Library", "UsbDkHelper.dll")
		if dir != "" && fileExists(p) {
			return syscall.NewLazyDLL(p)
		}
	}
	return systemDLL("UsbDkHelper.dll")
}

func fileExists(p string) bool {
	_, err := os.Stat(p)
	return err == nil
}

// systemDLL loads a DLL from System32 only. kernel32 is a KnownDLL, always loaded from there.
func systemDLL(name string) *syscall.LazyDLL {
	buf := make([]uint16, syscall.MAX_PATH)
	n, _, _ := kernel32.NewProc("GetSystemDirectoryW").Call(uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
	return syscall.NewLazyDLL(syscall.UTF16ToString(buf[:n]) + `\` + name)
}

// Layouts from UsbDk's UsbDkData.h, 64-bit.
const maxDeviceIDLen = 200

type usbdkDeviceID struct {
	deviceID   [maxDeviceIDLen]uint16 // e.g. USB\VID_18D1&PID_2D01
	instanceID [maxDeviceIDLen]uint16
}

type usbdkDeviceInfo struct {
	id       usbdkDeviceID
	filterID uint64
	port     uint64
	speed    uint64
	desc     [18]byte // USB_DEVICE_DESCRIPTOR, packed
	_        [6]byte
}

type usbdkConfigRequest struct {
	id    usbdkDeviceID
	index uint64
}

type usbdkTransferRequest struct {
	endpoint       uint64
	buffer         unsafe.Pointer
	length         uint64
	transferType   uint64
	isoPacketsSize uint64
	isoPackets     unsafe.Pointer
	bytesDone      uint64 // Result.GenResult
	usbdStatus     uint64
	isoResults     unsafe.Pointer
}

const (
	controlTransfer = 0
	bulkTransfer    = 1

	transferFailure      = 0
	transferSuccessAsync = 2

	usbdStatusDeviceGone = 0xC0007000
)

// Fails to compile where the layouts above don't match UsbDk's (e.g. 32-bit).
var (
	_ = [1]byte{}[unsafe.Sizeof(usbdkDeviceInfo{})-848]
	_ = [1]byte{}[unsafe.Sizeof(usbdkTransferRequest{})-72]
)

var (
	errTimeout    = errors.New("timeout")
	errDeviceGone = errors.New("device gone")
)

type usbDevice struct {
	id       usbdkDeviceID
	vid, pid uint16
	class    uint8
}

func (d usbDevice) key() string {
	return syscall.UTF16ToString(d.id.deviceID[:]) + `\` + syscall.UTF16ToString(d.id.instanceID[:])
}

func (d usbDevice) String() string { return fmt.Sprintf("%04x:%04x", d.vid, d.pid) }

func listDevices() ([]usbDevice, error) {
	if err := procGetDevicesList.Find(); err != nil {
		return nil, fmt.Errorf("UsbDk is not installed (see README): %w", err)
	}
	var list *usbdkDeviceInfo
	var count uint32
	if r, _, err := procGetDevicesList.Call(uintptr(unsafe.Pointer(&list)), uintptr(unsafe.Pointer(&count))); r == 0 {
		return nil, fmt.Errorf("UsbDk_GetDevicesList: %w", err)
	}
	defer procReleaseDevicesList.Call(uintptr(unsafe.Pointer(list)))
	var out []usbDevice
	for _, info := range unsafe.Slice(list, count) {
		out = append(out, usbDevice{
			id:    info.id,
			vid:   binary.LittleEndian.Uint16(info.desc[8:]),
			pid:   binary.LittleEndian.Uint16(info.desc[10:]),
			class: info.desc[4],
		})
	}
	return out, nil
}

// configDescriptor reads configuration 0, which works without redirecting the device.
func configDescriptor(d usbDevice) ([]byte, error) {
	req := usbdkConfigRequest{id: d.id}
	var desc *byte
	var size uint32
	if r, _, err := procGetConfigDescriptor.Call(uintptr(unsafe.Pointer(&req)), uintptr(unsafe.Pointer(&desc)),
		uintptr(unsafe.Pointer(&size))); r == 0 {
		return nil, fmt.Errorf("UsbDk_GetConfigurationDescriptor: %w", err)
	}
	defer procReleaseConfigDescr.Call(uintptr(unsafe.Pointer(desc)))
	return slices.Clone(unsafe.Slice(desc, size)), nil
}

// Vendors of Android phones and tablets, and of the chips inside unbranded tablets.
var androidVendors = map[uint16]bool{
	0x18d1: true, // Google
	0x04e8: true, // Samsung
	0x2717: true, // Xiaomi
	0x12d1: true, // Huawei
	0x17ef: true, // Lenovo
	0x22b8: true, // Motorola
	0x2a70: true, // OnePlus
	0x22d9: true, // OPPO, realme
	0x2d95: true, // vivo
	0x0fce: true, // Sony Mobile
	0x1004: true, // LG
	0x0bb4: true, // HTC
	0x0b05: true, // ASUS
	0x1949: true, // Amazon
	0x2e04: true, // HMD (Nokia)
	0x19d2: true, // ZTE
	0x2ae5: true, // Fairphone
	0x05c6: true, // Qualcomm
	0x0e8d: true, // MediaTek
	0x1782: true, // Unisoc
	0x2207: true, // Rockchip
	0x1f3a: true, // Allwinner
}

// mayProbe picks devices that are likely Android, since probing redirects them away from Windows
// for a moment: those with an ADB or PTP interface, and those from Android vendors that aren't
// only input, audio, video or storage devices (vendors such as Lenovo also make keyboards).
func mayProbe(d usbDevice) bool {
	if d.class == 9 { // hub
		return false
	}
	desc, err := configDescriptor(d)
	if err != nil {
		return false
	}
	other := false
	for b := desc; len(b) >= 2 && int(b[0]) >= 2 && int(b[0]) <= len(b); b = b[b[0]:] {
		if b[1] != 4 || len(b) < 9 { // interface descriptors only
			continue
		}
		class, sub, proto := b[5], b[6], b[7]
		switch {
		case class == 0xFF && sub == 0x42 && proto == 1, class == 6 && sub == 1 && proto == 1: // ADB, PTP
			return true
		case class != 1 && class != 3 && class != 8 && class != 0x0E: // audio, HID, storage, video
			other = true
		}
	}
	return androidVendors[d.vid] && other
}

type usbHandle struct {
	redirect uintptr // UsbDk handle
	system   syscall.Handle
	desc     []byte
	// One read stays outstanding per IN endpoint across calls: a read that times out is waited
	// on again rather than aborted, since aborting can leave the pipe unusable and loses data
	// that arrives meanwhile.
	reads map[uint8]*transfer
}

func openDevice(d usbDevice) (*usbHandle, error) {
	desc, err := configDescriptor(d)
	if err != nil {
		return nil, err
	}
	id := d.id
	r, _, err := procStartRedirect.Call(uintptr(unsafe.Pointer(&id)))
	if r == 0 || syscall.Handle(r) == syscall.InvalidHandle {
		return nil, fmt.Errorf("UsbDk_StartRedirect: %w", err)
	}
	sys, _, _ := procGetRedirectorSysHandle.Call(r)
	return &usbHandle{redirect: r, system: syscall.Handle(sys), desc: desc, reads: map[uint8]*transfer{}}, nil
}

// Close cancels outstanding reads and returns the device to Windows.
func (h *usbHandle) Close() error {
	for ep, t := range h.reads {
		procAbortPipe.Call(h.redirect, uintptr(ep))
		t.wait(syscall.INFINITE)
		t.close()
	}
	h.reads = nil
	procStopRedirect.Call(h.redirect)
	return nil
}

func isTimeout(err error) bool { return errors.Is(err, errTimeout) }

// isGone reports whether a transfer failed because the device was unplugged.
func isGone(err error) bool {
	for _, e := range []error{errDeviceGone, syscall.Errno(22), syscall.Errno(31), syscall.Errno(433),
		syscall.Errno(1167), syscall.ERROR_FILE_NOT_FOUND} {
		if errors.Is(err, e) {
			return true
		}
	}
	return false
}

// transfer is one UsbDk request. It is heap-allocated and stays referenced until it completes,
// since the driver writes its result and data asynchronously.
type transfer struct {
	req   usbdkTransferRequest
	ov    syscall.Overlapped
	buf   []byte
	done  bool // completed synchronously
	h     *usbHandle
	endpt uint8
}

func (h *usbHandle) start(proc *syscall.LazyProc, endpoint uint8, typ uint64, buf []byte) (*transfer, error) {
	e, _, err := procCreateEvent.Call(0, 1, 0, 0) // manual reset, not signaled
	if e == 0 {
		return nil, err
	}
	t := &transfer{buf: buf, h: h, endpt: endpoint}
	t.ov.HEvent = syscall.Handle(e)
	t.req = usbdkTransferRequest{endpoint: uint64(endpoint), length: uint64(len(buf)), transferType: typ}
	if len(buf) > 0 {
		t.req.buffer = unsafe.Pointer(&t.buf[0])
	}
	r, _, callErr := proc.Call(h.redirect, uintptr(unsafe.Pointer(&t.req)), uintptr(unsafe.Pointer(&t.ov)))
	switch r {
	case transferFailure:
		t.close()
		return nil, fmt.Errorf("endpoint %#x: %w", endpoint, callErr)
	case transferSuccessAsync:
	default:
		t.done = true
	}
	return t, nil
}

// wait reports whether the transfer completed within timeoutMs.
func (t *transfer) wait(timeoutMs uint32) bool {
	if t.done {
		return true
	}
	ev, _ := syscall.WaitForSingleObject(t.ov.HEvent, timeoutMs)
	t.done = ev != syscall.WAIT_TIMEOUT
	return t.done
}

// result returns the bytes transferred once the transfer completed.
func (t *transfer) result() (int, error) {
	var n uint32
	if r, _, err := procGetOverlappedResult.Call(uintptr(t.h.system), uintptr(unsafe.Pointer(&t.ov)),
		uintptr(unsafe.Pointer(&n)), 0); r == 0 {
		return 0, fmt.Errorf("endpoint %#x: %w", t.endpt, err)
	}
	switch t.req.usbdStatus {
	case 0:
		return int(t.req.bytesDone), nil
	case usbdStatusDeviceGone:
		return 0, errDeviceGone
	}
	return 0, fmt.Errorf("endpoint %#x: USBD status %#x", t.endpt, t.req.usbdStatus)
}

func (t *transfer) close() { syscall.CloseHandle(t.ov.HEvent) }

// run starts a transfer and waits for it, aborting it after timeoutMs.
func (h *usbHandle) run(proc *syscall.LazyProc, endpoint uint8, typ uint64, buf []byte, timeoutMs uint32) (int, error) {
	t, err := h.start(proc, endpoint, typ, buf)
	if err != nil {
		return 0, err
	}
	defer t.close()
	if !t.wait(timeoutMs) {
		procAbortPipe.Call(h.redirect, uintptr(endpoint))
		t.wait(syscall.INFINITE)
		return 0, errTimeout
	}
	return t.result()
}

func (h *usbHandle) control(requestType, request uint8, value, index uint16, data []byte, timeoutMs uint32) (int, error) {
	// Control transfers carry the setup packet in front of the data, and go through ReadPipe
	// or WritePipe by direction, as in libusb's UsbDk backend.
	buf := make([]byte, 8+len(data))
	buf[0], buf[1] = requestType, request
	binary.LittleEndian.PutUint16(buf[2:], value)
	binary.LittleEndian.PutUint16(buf[4:], index)
	binary.LittleEndian.PutUint16(buf[6:], uint16(len(data)))
	copy(buf[8:], data)
	proc := procWritePipe
	if requestType&0x80 != 0 {
		proc = procReadPipe
	}
	n, err := h.run(proc, 0, controlTransfer, buf, timeoutMs)
	if err != nil {
		return 0, err
	}
	if requestType&0x80 != 0 {
		copy(data, buf[8:])
	}
	return max(n-8, 0), nil
}

func (h *usbHandle) bulk(endpoint uint8, data []byte, timeoutMs uint32) (int, error) {
	if endpoint&0x80 == 0 {
		return h.run(procWritePipe, endpoint, bulkTransfer, data, timeoutMs)
	}
	t := h.reads[endpoint]
	if t == nil {
		var err error
		if t, err = h.start(procReadPipe, endpoint, bulkTransfer, make([]byte, len(data))); err != nil {
			return 0, err
		}
		h.reads[endpoint] = t
	}
	if !t.wait(timeoutMs) {
		return 0, errTimeout
	}
	delete(h.reads, endpoint)
	defer t.close()
	n, err := t.result()
	return copy(data, t.buf[:n]), err
}

// A redirected device belongs to this process entirely.
func (h *usbHandle) claim(iface uint32) error { return nil }
func (h *usbHandle) release(iface uint32)     {}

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

// checkSetup reports whether UsbDk is installed and its driver answers.
func checkSetup() map[string]bool {
	ok := procGetDevicesList.Find() == nil
	if ok {
		var list *usbdkDeviceInfo
		var count uint32
		r, _, _ := procGetDevicesList.Call(uintptr(unsafe.Pointer(&list)), uintptr(unsafe.Pointer(&count)))
		ok = r != 0
		if ok {
			procReleaseDevicesList.Call(uintptr(unsafe.Pointer(list)))
		}
	}
	return map[string]bool{"usbdk": ok}
}

func requestAccess() {}
