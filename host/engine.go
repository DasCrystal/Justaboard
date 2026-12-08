package main

import (
	"bufio"
	"encoding/json"
	"log"
	"os"
	"strings"
	"sync"
)

// Engine mode: the desktop app runs the host as a child process and talks JSON lines.
//
// stdin, from the app:
//
//	{"type":"config","config":{...}}   panel configuration, forwarded to the tablet (layout.dart)
//
// stdout, to the app:
//
//	{"type":"state","state":"none|waiting|connected","device":"18d1:2d01"}
//	{"type":"log","message":"..."}
//
// When stdin closes (the app quit or crashed) the engine releases held input and exits, so it
// never outlives the app.

// The largest config a frame can carry: its length field is 16 bits and counts the kind byte.
const maxConfig = 65534

var (
	stdoutMu sync.Mutex
	stdout   = json.NewEncoder(os.Stdout)

	configMu      sync.Mutex
	configData    []byte
	configVersion int
)

func emit(v any) {
	if !*engineMode {
		return
	}
	stdoutMu.Lock()
	defer stdoutMu.Unlock()
	stdout.Encode(v)
}

type logWriter struct{}

func (logWriter) Write(p []byte) (int, error) {
	emit(map[string]string{"type": "log", "message": strings.TrimRight(string(p), "\n")})
	return len(p), nil
}

func setState(state string, d usbDevice) {
	if !*engineMode {
		return
	}
	emit(map[string]string{"type": "state", "state": state, "device": d.String()})
}

// currentConfig returns the config to send and its version; data is nil before the first one.
func currentConfig() (version int, data []byte) {
	configMu.Lock()
	defer configMu.Unlock()
	return configVersion, configData
}

func startEngine() {
	log.SetFlags(0)
	log.SetOutput(logWriter{})
	go func() {
		in := bufio.NewScanner(os.Stdin)
		in.Buffer(make([]byte, 1<<16), 1<<20)
		for in.Scan() {
			var msg struct {
				Type   string          `json:"type"`
				Config json.RawMessage `json:"config"`
			}
			if err := json.Unmarshal(in.Bytes(), &msg); err != nil {
				log.Printf("engine: bad message: %v", err)
				continue
			}
			switch msg.Type {
			case "config":
				if len(msg.Config) > maxConfig {
					log.Printf("engine: config too large (%d bytes)", len(msg.Config))
					continue
				}
				configMu.Lock()
				configData = []byte(msg.Config)
				configVersion++
				configMu.Unlock()
			}
		}
		stop()
	}()
}
