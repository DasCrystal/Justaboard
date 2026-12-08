#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kMenuShow = 1;
constexpr UINT kMenuQuit = 2;

// Sent to all top-level windows when Explorer (and so the tray) restarts.
const UINT kTaskbarCreated = RegisterWindowMessage(L"TaskbarCreated");

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  shell_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "justaboard/shell",
      &flutter::StandardMethodCodec::GetInstance());
  shell_->SetMethodCallHandler([this](const auto& call, auto result) {
    HWND hwnd = GetHandle();
    const std::string& method = call.method_name();
    if (method == "show") {
      ShowWindow(hwnd, SW_SHOW);
      if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
      SetForegroundWindow(hwnd);
    } else if (method == "hide") {
      ShowWindow(hwnd, SW_HIDE);
    } else if (method == "exit") {
      result->Success();
      DestroyWindow(hwnd);  // quits, see SetQuitOnClose in main.cpp
      return;
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  });
  AddTrayIcon();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::AddTrayIcon() {
  tray_.cbSize = sizeof(tray_);
  tray_.hWnd = GetHandle();
  tray_.uID = 1;
  tray_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_.uCallbackMessage = kTrayMessage;
  tray_.hIcon = static_cast<HICON>(LoadImage(GetModuleHandle(nullptr),
                                             MAKEINTRESOURCE(IDI_APP_ICON),
                                             IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                                             GetSystemMetrics(SM_CYSMICON), 0));
  wcscpy_s(tray_.szTip, L"Justaboard");
  Shell_NotifyIcon(NIM_ADD, &tray_);
}

void FlutterWindow::ShowTrayMenu() {
  HWND hwnd = GetHandle();
  HMENU menu = CreatePopupMenu();
  AppendMenu(menu, MF_STRING, kMenuShow, L"\u986F\u793A");  // "Show"
  AppendMenu(menu, MF_STRING, kMenuQuit, L"\u7D50\u675F");  // "Quit"
  POINT p;
  GetCursorPos(&p);
  SetForegroundWindow(hwnd);  // so the menu closes when clicking elsewhere
  UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                            p.x, p.y, 0, hwnd, nullptr);
  DestroyMenu(menu);
  if (cmd == kMenuShow) InvokeShell("trayShow");
  if (cmd == kMenuQuit) InvokeShell("trayQuit");
}

void FlutterWindow::InvokeShell(const char* method) {
  if (shell_) shell_->InvokeMethod(method, nullptr);
}

void FlutterWindow::OnDestroy() {
  if (tray_.hWnd) {
    Shell_NotifyIcon(NIM_DELETE, &tray_);
    tray_.hWnd = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (message == kTaskbarCreated) {
    AddTrayIcon();
    return 0;
  }
  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_CLOSE:
      InvokeShell("closeRequested");
      return 0;
    case kTrayMessage:
      switch (LOWORD(lparam)) {
        case WM_LBUTTONUP:
          InvokeShell("trayShow");
          return 0;
        case WM_RBUTTONUP:
        case WM_CONTEXTMENU:
          ShowTrayMenu();
          return 0;
      }
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
