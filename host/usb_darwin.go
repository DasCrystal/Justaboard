package main

/*
#cgo LDFLAGS: -framework IOKit -framework CoreFoundation
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>
#include <CoreFoundation/CoreFoundation.h>

typedef IOUSBDeviceInterface320 **jb_device;
typedef IOUSBInterfaceInterface300 **jb_interface;

typedef struct { uint64_t id; uint16_t vid, pid; uint8_t cls; } jb_info;

enum { jb_ok, jb_timeout, jb_stalled, jb_gone, jb_other };

static int jb_classify(IOReturn r) {
	switch (r) {
	case kIOReturnSuccess: return jb_ok;
	case kIOUSBTransactionTimeout: return jb_timeout;
	case kIOUSBPipeStalled: return jb_stalled;
	case kIOReturnNoDevice: case kIOReturnNotResponding: case kIOReturnAborted: return jb_gone;
	default: return jb_other;
	}
}

static int jb_number(io_service_t s, CFStringRef key, int64_t *out) {
	CFTypeRef v = IORegistryEntryCreateCFProperty(s, key, kCFAllocatorDefault, 0);
	if (!v) return 0;
	int ok = CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)v, kCFNumberSInt64Type, out);
	CFRelease(v);
	return ok;
}

// jb_list fills up to max entries and returns how many devices there are, or -1.
static int jb_list(jb_info *out, int max) {
	io_iterator_t it;
	if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) != KERN_SUCCESS) return -1;
	int n = 0;
	io_service_t s;
	while ((s = IOIteratorNext(it))) {
		int64_t vid, pid, cls = 0;
		uint64_t id;
		if (jb_number(s, CFSTR("idVendor"), &vid) && jb_number(s, CFSTR("idProduct"), &pid) &&
		    IORegistryEntryGetRegistryEntryID(s, &id) == KERN_SUCCESS) {
			jb_number(s, CFSTR("bDeviceClass"), &cls);
			if (n < max) out[n] = (jb_info){id, (uint16_t)vid, (uint16_t)pid, (uint8_t)cls};
			n++;
		}
		IOObjectRelease(s);
	}
	IOObjectRelease(it);
	return n;
}

static jb_device jb_open(uint64_t id, IOReturn *err) {
	io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id));
	if (!s) { *err = kIOReturnNoDevice; return NULL; }
	IOCFPlugInInterface **plugin = NULL;
	SInt32 score;
	*err = IOCreatePlugInInterfaceForService(s, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugin, &score);
	IOObjectRelease(s);
	if (*err != KERN_SUCCESS || !plugin) return NULL;
	jb_device dev = NULL;
	HRESULT hr = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID320), (LPVOID *)&dev);
	IODestroyPlugInInterface(plugin);
	if (hr || !dev) { *err = kIOReturnError; return NULL; }
	return dev;
}

static IOReturn jb_device_open(jb_device d) { return (*d)->USBDeviceOpen(d); }

static void jb_device_close(jb_device d, int opened) {
	if (opened) (*d)->USBDeviceClose(d);
	(*d)->Release(d);
}

static IOReturn jb_control(jb_device d, uint8_t type, uint8_t req, uint16_t value, uint16_t index,
                           void *data, uint16_t len, uint32_t timeout, uint32_t *done) {
	IOUSBDevRequestTO r = {
		.bmRequestType = type, .bRequest = req, .wValue = value, .wIndex = index, .wLength = len,
		.pData = data, .noDataTimeout = timeout, .completionTimeout = timeout,
	};
	IOReturn e = (*d)->DeviceRequestTO(d, &r);
	*done = r.wLenDone;
	return e;
}

// jb_open_interface opens interface number iface, configuring the device first if needed.
static jb_interface jb_open_interface(jb_device d, uint8_t iface, IOReturn *err) {
	UInt8 config = 0;
	if ((*d)->GetConfiguration(d, &config) == kIOReturnSuccess && config == 0) {
		IOUSBConfigurationDescriptorPtr desc;
		if ((*d)->GetConfigurationDescriptorPtr(d, 0, &desc) == kIOReturnSuccess)
			(*d)->SetConfiguration(d, desc->bConfigurationValue);
	}
	IOUSBFindInterfaceRequest req = {
		kIOUSBFindInterfaceDontCare, kIOUSBFindInterfaceDontCare,
		kIOUSBFindInterfaceDontCare, kIOUSBFindInterfaceDontCare,
	};
	io_iterator_t it;
	*err = (*d)->CreateInterfaceIterator(d, &req, &it);
	if (*err) return NULL;
	jb_interface found = NULL;
	io_service_t s;
	while (!found && (s = IOIteratorNext(it))) {
		IOCFPlugInInterface **plugin = NULL;
		SInt32 score;
		if (IOCreatePlugInInterfaceForService(s, kIOUSBInterfaceUserClientTypeID, kIOCFPlugInInterfaceID, &plugin, &score) == KERN_SUCCESS && plugin) {
			jb_interface intf = NULL;
			(*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID300), (LPVOID *)&intf);
			IODestroyPlugInInterface(plugin);
			UInt8 num;
			if (intf && (*intf)->GetInterfaceNumber(intf, &num) == kIOReturnSuccess && num == iface) found = intf;
			else if (intf) (*intf)->Release(intf);
		}
		IOObjectRelease(s);
	}
	IOObjectRelease(it);
	if (!found) { *err = kIOReturnNotFound; return NULL; }
	*err = (*found)->USBInterfaceOpen(found);
	if (*err) { (*found)->Release(found); return NULL; }
	return found;
}

static void jb_interface_close(jb_interface i) {
	(*i)->USBInterfaceClose(i);
	(*i)->Release(i);
}

// jb_bulk_pipes finds the bulk pipes: references for transfers and endpoint addresses.
static int jb_bulk_pipes(jb_interface i, uint8_t *inRef, uint8_t *inAddr, uint8_t *outRef, uint8_t *outAddr) {
	UInt8 n = 0;
	if ((*i)->GetNumEndpoints(i, &n)) return 0;
	for (UInt8 ref = 1; ref <= n; ref++) {
		UInt8 dir, num, type, interval;
		UInt16 maxPacket;
		if ((*i)->GetPipeProperties(i, ref, &dir, &num, &type, &maxPacket, &interval) || type != kUSBBulk) continue;
		if (dir == kUSBIn) { *inRef = ref; *inAddr = num | 0x80; }
		else if (dir == kUSBOut) { *outRef = ref; *outAddr = num; }
	}
	return *inRef && *outRef;
}

static IOReturn jb_read(jb_interface i, uint8_t ref, void *buf, uint32_t *size, uint32_t timeout) {
	return (*i)->ReadPipeTO(i, ref, buf, size, timeout, timeout);
}

static IOReturn jb_write(jb_interface i, uint8_t ref, void *buf, uint32_t size, uint32_t timeout) {
	return (*i)->WritePipeTO(i, ref, buf, size, timeout, timeout);
}

static IOReturn jb_timeout_code(void) { return kIOUSBTransactionTimeout; }

static void jb_clear_stall(jb_interface i, uint8_t ref) { (*i)->ClearPipeStallBothEnds(i, ref); }
*/
import "C"

import (
	"errors"
	"fmt"
	"unsafe"
)

// Minimal IOKit USB access. Android devices have no macOS driver, so they can be opened
// directly; no setup is needed for USB.

type usbDevice struct {
	id       uint64 // IORegistry entry ID, new on every plug
	vid, pid uint16
	class    uint8
}

func (d usbDevice) key() string { return fmt.Sprint(d.id) }

func (d usbDevice) String() string { return fmt.Sprintf("%04x:%04x", d.vid, d.pid) }

func listDevices() ([]usbDevice, error) {
	buf := make([]C.jb_info, 256)
	n := int(C.jb_list(&buf[0], C.int(len(buf))))
	if n < 0 {
		return nil, errors.New("listing USB devices failed")
	}
	var out []usbDevice
	for _, i := range buf[:min(n, len(buf))] {
		if i.cls == 9 { // hubs
			continue
		}
		out = append(out, usbDevice{uint64(i.id), uint16(i.vid), uint16(i.pid), uint8(i.cls)})
	}
	return out, nil
}

// mayProbe: a probe is a few control requests that devices without accessory support ignore.
func mayProbe(d usbDevice) bool { return true }

type ioError C.IOReturn

func (e ioError) Error() string { return fmt.Sprintf("IOReturn %#x", uint32(e)) }

func ioErr(r C.IOReturn) error {
	if r == 0 {
		return nil
	}
	return ioError(r)
}

type usbHandle struct {
	dev            C.jb_device
	opened         bool
	intf           C.jb_interface
	inRef, outRef  C.uint8_t
	inAddr, outAdr uint8
}

func openDevice(d usbDevice) (*usbHandle, error) {
	var r C.IOReturn
	dev := C.jb_open(C.uint64_t(d.id), &r)
	if dev == nil {
		return nil, ioErr(r)
	}
	// Control requests work without opening, so a device in use elsewhere can still be probed.
	return &usbHandle{dev: dev, opened: C.jb_device_open(dev) == 0}, nil
}

func (h *usbHandle) Close() error {
	if h.intf != nil {
		C.jb_interface_close(h.intf)
	}
	C.jb_device_close(h.dev, boolInt(h.opened))
	return nil
}

func boolInt(b bool) C.int {
	if b {
		return 1
	}
	return 0
}

func classify(err error) C.int {
	var e ioError
	if !errors.As(err, &e) {
		return C.jb_other
	}
	return C.jb_classify(C.IOReturn(e))
}

func isTimeout(err error) bool { return err != nil && classify(err) == C.jb_timeout }

// isGone reports whether a transfer failed because the device was unplugged.
func isGone(err error) bool { return err != nil && classify(err) == C.jb_gone }

func (h *usbHandle) control(requestType, request uint8, value, index uint16, data []byte, timeoutMs uint32) (int, error) {
	var done C.uint32_t
	var p unsafe.Pointer
	if len(data) > 0 {
		p = unsafe.Pointer(&data[0])
	}
	r := C.jb_control(h.dev, C.uint8_t(requestType), C.uint8_t(request), C.uint16_t(value), C.uint16_t(index),
		p, C.uint16_t(len(data)), C.uint32_t(timeoutMs), &done)
	return int(done), ioErr(r)
}

func (h *usbHandle) bulkEndpoints(iface uint8) (in, out uint8, err error) {
	var r C.IOReturn
	h.intf = C.jb_open_interface(h.dev, C.uint8_t(iface), &r)
	if h.intf == nil {
		return 0, 0, fmt.Errorf("opening interface: %w", ioErr(r))
	}
	var inAddr, outAddr C.uint8_t
	if C.jb_bulk_pipes(h.intf, &h.inRef, &inAddr, &h.outRef, &outAddr) == 0 {
		return 0, 0, errors.New("bulk endpoints not found")
	}
	h.inAddr, h.outAdr = uint8(inAddr), uint8(outAddr)
	return h.inAddr, h.outAdr, nil
}

// The interface is opened, exclusively, by bulkEndpoints.
func (h *usbHandle) claim(iface uint32) error { return nil }
func (h *usbHandle) release(iface uint32)     {}

func (h *usbHandle) bulk(endpoint uint8, data []byte, timeoutMs uint32) (int, error) {
	if len(data) == 0 {
		return 0, nil
	}
	p := unsafe.Pointer(&data[0])
	if endpoint&0x80 != 0 {
		size := C.uint32_t(len(data))
		r := C.jb_read(h.intf, h.inRef, p, &size, C.uint32_t(timeoutMs))
		if C.jb_classify(r) == C.jb_stalled {
			// Recover and let the caller treat it like a read that timed out.
			C.jb_clear_stall(h.intf, h.inRef)
			return 0, ioError(C.jb_timeout_code())
		}
		return int(size), ioErr(r)
	}
	r := C.jb_write(h.intf, h.outRef, p, C.uint32_t(len(data)), C.uint32_t(timeoutMs))
	return len(data), ioErr(r)
}
