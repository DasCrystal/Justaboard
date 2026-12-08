//go:build windows && bundle

package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"unsafe"
)

// The single-file Windows build (scripts/build-windows.ps1) embeds the desktop app, the Flutter
// bundle from desktop/, as app.zip. Started without flags, the executable unpacks it once per
// version under %LOCALAPPDATA%\Justaboard\app and starts it; the app runs this executable again
// with -engine and finds it through JUSTABOARD_EXE.

//go:embed app.zip
var appZip []byte

func launchUI() bool {
	if err := launch(); err != nil {
		msg, _ := syscall.UTF16PtrFromString("Justaboard 無法啟動：\n" + err.Error())
		title, _ := syscall.UTF16PtrFromString("Justaboard")
		systemDLL("user32.dll").NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(msg)), uintptr(unsafe.Pointer(title)), 0x10)
	}
	return true
}

func launch() error {
	sum := sha256.Sum256(appZip)
	base := filepath.Join(os.Getenv("LOCALAPPDATA"), "Justaboard", "app")
	dir := filepath.Join(base, hex.EncodeToString(sum[:8]))
	if _, err := os.Stat(filepath.Join(dir, ".complete")); err != nil {
		if err := unpack(dir); err != nil {
			return fmt.Errorf("unpacking: %w", err)
		}
	}
	removeOldVersions(base, filepath.Base(dir))
	self, err := os.Executable()
	if err != nil {
		return err
	}
	cmd := exec.Command(filepath.Join(dir, "justaboard.exe"))
	cmd.Dir = dir
	cmd.Env = append(os.Environ(), "JUSTABOARD_EXE="+self)
	return cmd.Start()
}

func unpack(dir string) error {
	tmp := dir + ".tmp"
	os.RemoveAll(tmp)
	r, err := zip.NewReader(bytes.NewReader(appZip), int64(len(appZip)))
	if err != nil {
		return err
	}
	for _, f := range r.File {
		path := filepath.Join(tmp, filepath.FromSlash(f.Name))
		if !strings.HasPrefix(path, tmp+string(filepath.Separator)) {
			return fmt.Errorf("bad path in archive: %s", f.Name)
		}
		if f.FileInfo().IsDir() {
			if err := os.MkdirAll(path, 0o755); err != nil {
				return err
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			return err
		}
		if err := extract(f, path); err != nil {
			return err
		}
	}
	if err := os.WriteFile(filepath.Join(tmp, ".complete"), nil, 0o644); err != nil {
		return err
	}
	os.RemoveAll(dir)
	return os.Rename(tmp, dir)
}

func extract(f *zip.File, path string) error {
	in, err := f.Open()
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(path)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	return out.Close()
}

// removeOldVersions deletes other unpacked versions. One still running can't be renamed, since
// its files are open, and is left for next time.
func removeOldVersions(base, keep string) {
	entries, _ := os.ReadDir(base)
	for _, e := range entries {
		if e.Name() == keep {
			continue
		}
		old := filepath.Join(base, e.Name())
		gone := old + ".delete"
		if os.Rename(old, gone) == nil {
			os.RemoveAll(gone)
		} else if strings.HasSuffix(e.Name(), ".delete") || strings.HasSuffix(e.Name(), ".tmp") {
			os.RemoveAll(old)
		}
	}
}
