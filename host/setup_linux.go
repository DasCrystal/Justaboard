package main

import "os"

// checkSetup reports what the wizard in the desktop app sets up: access to /dev/uhid (granted by
// the udev rule) for creating the HID device.
func checkSetup() map[string]bool {
	f, err := os.OpenFile("/dev/uhid", os.O_RDWR, 0)
	if err == nil {
		f.Close()
	}
	return map[string]bool{"uhid": err == nil}
}

func requestAccess() {}

// mayProbe: a probe is a few control requests that devices without accessory support ignore.
func mayProbe(d usbDevice) bool { return true }
