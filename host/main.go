// Command justaboard-host connects a Justaboard tablet over USB. It switches Android devices into
// accessory mode (Android Open Accessory), receives the app's HID reports and replays them as
// input: through a uhid device on Linux, so the tablet appears as a keyboard, mouse and pen, and
// through input injection on Windows (UsbDk for USB) and macOS.
//
// Run alone it is a daemon. The desktop app runs it with -engine, see engine.go.
package main

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"maps"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// Must match UsbHidTransport.kt and accessory_filter.xml.
const (
	manufacturer = "Justaboard"
	model        = "Justaboard Host"

	kindHello      = 1
	kindDescriptor = 2
	kindInput      = 3
	kindConfig     = 4

	protocolVersion = 1

	// Without a reply to hello for this long, the app is considered gone (matches the app's timeout).
	appTimeout = 3 * time.Second

	// The app reads at most this much per transfer, so longer writes are split.
	maxTransfer = 16384
)

// Android Open Accessory.
const (
	vidGoogle      = 0x18d1
	aoaGetProtocol = 51
	aoaSendString  = 52
	aoaStart       = 53
)

var (
	dump        = flag.Bool("dump", false, "print reports instead of creating a HID device")
	engineMode  = flag.Bool("engine", false, "talk JSON lines over stdin/stdout (used by the desktop app)")
	checkMode   = flag.Bool("check", false, "print the state of required system setup as JSON and exit")
	requestMode = flag.Bool("request-access", false, "ask for the input permission where the system has one (macOS)")
)

// quit is closed on interrupt, or in engine mode when stdin closes.
var quit = make(chan struct{})

// hidDevice replays the app's reports as input on this computer. Closing it releases
// everything still pressed.
type hidDevice interface {
	input(report []byte) error
	Close() error
}

func main() {
	flag.Parse()
	log.SetFlags(log.Ltime)
	if *checkMode {
		json.NewEncoder(os.Stdout).Encode(checkSetup())
		return
	}
	if *requestMode {
		requestAccess()
		return
	}
	if flag.NFlag() == 0 && launchUI() {
		return
	}
	if *engineMode {
		startEngine()
	}
	go func() {
		sig := make(chan os.Signal, 1)
		signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
		<-sig
		stop()
	}()

	// Devices already probed or failed, forgotten once they are unplugged.
	probed := map[string]bool{}
	failed := map[string]bool{}
	for {
		select {
		case <-quit:
			return
		default:
		}
		devices, err := listDevices()
		if err != nil {
			log.Fatal(err)
		}
		present := map[string]bool{}
		for _, d := range devices {
			present[d.key()] = true
		}
		gone := func(k string, _ bool) bool { return !present[k] }
		maps.DeleteFunc(probed, gone)
		maps.DeleteFunc(failed, gone)
		for _, d := range devices {
			key := d.key()
			if isAccessory(d) && !failed[key] {
				if err := serve(d); err != nil {
					log.Printf("%v: %v (replug to retry)", d, err)
					failed[key] = true
				}
				setState("none", d)
				continue
			}
			if probed[key] || !mayProbe(d) {
				continue
			}
			probed[key] = true
			switchToAccessory(d)
		}
		select {
		case <-quit:
		case <-time.After(time.Second):
		}
	}
}

// stop lets serve release what is held, since injected input (Windows, macOS) outlives the
// process, then exits.
func stop() {
	select {
	case <-quit:
		return
	default:
	}
	close(quit)
	time.AfterFunc(2*time.Second, func() { os.Exit(0) })
}

func isAccessory(d usbDevice) bool {
	return d.vid == vidGoogle && d.pid >= 0x2d00 && d.pid <= 0x2d05
}

// switchToAccessory asks an Android device to re-enumerate in accessory mode. Other devices,
// and ones we lack permission for, are skipped quietly.
func switchToAccessory(d usbDevice) {
	h, err := openDevice(d)
	if err != nil {
		return
	}
	defer h.Close()
	ver := make([]byte, 2)
	if _, err := h.control(0xC0, aoaGetProtocol, 0, 0, ver, 1000); err != nil || ver[0] == 0 {
		return
	}
	for i, s := range []string{manufacturer, model, "Justaboard USB input", "1", "", ""} {
		if _, err := h.control(0x40, aoaSendString, 0, uint16(i), append([]byte(s), 0), 1000); err != nil {
			log.Printf("%v: sending accessory info: %v", d, err)
			return
		}
	}
	if _, err := h.control(0x40, aoaStart, 0, 0, nil, 1000); err != nil {
		log.Printf("%v: starting accessory mode: %v", d, err)
		return
	}
	log.Printf("%v: switching to accessory mode", d)
}

// serve runs one accessory connection until the device goes away.
func serve(d usbDevice) error {
	h, err := openDevice(d)
	if err != nil {
		return err
	}
	defer h.Close()
	in, out, err := h.bulkEndpoints(0)
	if err != nil {
		return err
	}
	if err := h.claim(0); err != nil {
		return fmt.Errorf("claiming interface: %w", err)
	}
	defer h.release(0)
	log.Printf("%v: accessory connected, waiting for the app", d)
	setState("waiting", d)

	var dev hidDevice
	var descriptor []byte
	defer func() {
		if dev != nil {
			dev.Close()
			log.Printf("%v: HID device removed", d)
		}
	}()

	write := func(data []byte, timeoutMs uint32) error {
		for len(data) > 0 {
			n := min(len(data), maxTransfer)
			if _, err := h.bulk(out, data[:n], timeoutMs); err != nil {
				return err
			}
			data = data[n:]
		}
		return nil
	}

	hello := frame(kindHello, []byte{protocolVersion})
	var lastHello, lastReply time.Time
	sentConfig := -1 // config version the app has
	buf := make([]byte, 16384)
	var pending []byte
	for {
		select {
		case <-quit:
			return nil
		default:
		}
		// Hello doubles as a heartbeat: the app may (re)open the accessory at any time, and
		// considers the host gone when hellos stop.
		if time.Since(lastHello) > time.Second {
			lastHello = time.Now()
			if err := write(hello, 500); err != nil && !isTimeout(err) {
				return fmt.Errorf("sending hello: %w", err)
			}
		}
		// The app closed or stopped answering: drop the device so nothing stays pressed or in range.
		if descriptor != nil && time.Since(lastReply) > appTimeout {
			if dev != nil {
				dev.Close()
				dev = nil
				log.Printf("%v: app stopped answering, HID device removed", d)
			}
			descriptor = nil
			sentConfig = -1
			setState("waiting", d)
		}
		if descriptor != nil {
			if v, data := currentConfig(); v != sentConfig && data != nil {
				if err := write(frame(kindConfig, data), 2000); err != nil {
					return fmt.Errorf("sending config: %w", err)
				}
				sentConfig = v
			}
		}
		n, err := h.bulk(in, buf, 500)
		if isTimeout(err) {
			continue
		}
		if err != nil {
			if isGone(err) {
				log.Printf("%v: disconnected", d)
				return nil
			}
			return fmt.Errorf("reading: %w", err)
		}
		pending = append(pending, buf[:n]...)
		for len(pending) >= 2 {
			size := int(binary.LittleEndian.Uint16(pending))
			if len(pending) < 2+size {
				break
			}
			msg := pending[2 : 2+size]
			pending = pending[2+size:]
			if size == 0 {
				continue
			}
			switch body := msg[1:]; msg[0] {
			case kindDescriptor:
				lastReply = time.Now()
				// Sent again after every hello; only a changed descriptor needs a new device.
				if bytes.Equal(body, descriptor) {
					continue
				}
				if descriptor == nil {
					setState("connected", d)
				}
				descriptor = bytes.Clone(body)
				if *dump {
					log.Printf("%v: descriptor (%d bytes) % x", d, len(body), body)
					continue
				}
				if dev != nil {
					dev.Close()
				}
				dev, err = createHID("Justaboard USB", d.String(), descriptor)
				if err != nil {
					return fmt.Errorf("creating HID device (see README): %w", err)
				}
				log.Printf("%v: HID device created", d)
			case kindInput:
				if *dump {
					log.Printf("report % x", body)
				} else if dev != nil {
					if err := dev.input(body); err != nil {
						return fmt.Errorf("HID input: %w", err)
					}
				}
			}
		}
	}
}

func frame(kind byte, body []byte) []byte {
	f := make([]byte, 3, 3+len(body))
	binary.LittleEndian.PutUint16(f, uint16(1+len(body)))
	f[2] = kind
	return append(f, body...)
}
