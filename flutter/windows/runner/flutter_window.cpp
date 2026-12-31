#include "flutter_window.h"

#include <desktop_multi_window/desktop_multi_window_plugin.h>
#include <texture_rgba_renderer/texture_rgba_renderer_plugin_c_api.h>
#include <flutter_gpu_texture_renderer/flutter_gpu_texture_renderer_plugin_c_api.h>

#include "flutter/generated_plugin_registrant.h"

#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <shlobj.h>

#pragma comment(lib, "dwmapi.lib")

#include <fstream>
#include <optional>
#include <memory>
#include <string>
#include <unordered_map>

#include "resource.h"
#include "win32_desktop.h"

namespace {

// If the window is resized between the creation of the Flutter surface and the
// present of the first frame - which is what the PowerToys FancyZones option
// "Move newly created windows to their last known zone" does - the embedder's
// resize synchronization enters kResizeStarted and from then on only presents
// frames that match the new size. A frame already generated for the old size
// is rejected, nothing schedules a matching one, and the window stays white
// until a real resize re-enters OnWindowSizeChanged, which resets the resize
// target and resends the window metrics. That is why minimize/restore heals
// it; ForceChildRefresh() below does the same programmatically.
// https://github.com/rustdesk/rustdesk/issues/6756
// https://github.com/flutter/flutter/issues/159630
//
// The timer below drives that recovery. Two subtleties, verified against the
// embedder sources (identical in 3.24.5 and 3.44.0):
// - FlutterViewController::ForceRedraw() only schedules a frame when NO resize
//   is pending (resize_status_ == kDone), so it cannot heal the wedge above.
//   It is kept as a cheap first kick for the case it was designed for: a
//   window created hidden and shown later, with nothing scheduling a frame.
// - The SetNextFrameCallback used to detect the first frame fires when a frame
//   is GENERATED (raster thread), even if the resize gate then rejects its
//   present. So it must not be the only stop condition: one final
//   ForceChildRefresh() is issued to guarantee a present at the current size.
//   Note this premise is not load-bearing, and the redundancy is deliberate:
//   if the callback in fact only fired on a successful present, then
//   first_frame_rendered_ would stay false and the timer below would keep
//   nudging until it healed.
// This also relies on HandleTopLevelWindowProc not consuming WM_TIMER (no
// plugin registers a delegate for it today).
constexpr UINT_PTR kForceRedrawTimerId = 0xFB15;
constexpr UINT kForceRedrawIntervalMs = 200;
// Give up eventually (with a log), so a genuinely stuck engine doesn't keep a
// timer alive forever. 25 * 200ms covers slow starts comfortably.
constexpr UINT kForceRedrawMaxTries = 25;
// The first ticks use the cheap ForceRedraw(); later ticks use
// ForceChildRefresh(), which may block the platform thread for up to 2x100ms
// per call (each nudge re-enters the 100ms resize wait).
constexpr UINT kForceRedrawCheapTries = 2;
constexpr UINT kTrayCallbackMessage = WM_APP + 101;
constexpr UINT kTrayIconId = 1;
constexpr UINT_PTR kMenuTrayShow = 41001;
constexpr UINT_PTR kMenuTrayLock = 41002;
constexpr UINT_PTR kMenuTrayHelp = 41003;
constexpr UINT_PTR kMenuTrayUpdate = 41004;
constexpr UINT_PTR kMenuTrayQuit = 41005;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int len = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return L"";
  std::wstring out(len, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      &out[0], len);
  return out;
}

bool IsMainWindowProcess() {
  const wchar_t* cmd = GetCommandLineW();
  if (!cmd) return true;
  std::wstring s(cmd);
  const wchar_t* sub_flags[] = {
      L"--connect", L"--file-transfer", L"--port-forward", L"--terminal",
      L"--view-camera", L"--cm", L"--install", L"--tray", L"--server",
      L"--service",
  };
  for (const auto* flag : sub_flags) {
    if (s.find(flag) != std::wstring::npos) {
      return false;
    }
  }
  return true;
}

// A nonzero intermediate width can time out before Flutter resizes its surface.// Restoring the old width then leaves that intermediate resize pending. Zero
// width resends metrics without creating a new resize target, as in the plugin.
void ForceChildRefresh(HWND child) {
  if (!child) {
    return;
  }
  // FancyZones can queue a hide before the Flutter view is reparented.
  if ((GetWindowLongPtr(child, GWL_STYLE) & WS_VISIBLE) == 0) {
    ShowWindow(child, SW_SHOWNA);
  }
  RECT rect;
  GetWindowRect(child, &rect);
  LONG width = rect.right - rect.left;
  LONG height = rect.bottom - rect.top;
  SetWindowPos(child, nullptr, 0, 0, 0, height,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOMOVE | SWP_FRAMECHANGED);
  SetWindowPos(child, nullptr, 0, 0, width, height,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOMOVE | SWP_FRAMECHANGED);
}

bool IsCmWindowProcess() {
  const wchar_t* cmd = GetCommandLineW();
  if (!cmd) return false;
  std::wstring s(cmd);
  return s.find(L"--cm") != std::wstring::npos;
}

HWND g_runner_window_handle = nullptr;

// Auxiliary windows (file transfer / terminal / port forward / camera) are
// created by the desktop_multi_window plugin with a "hidden" title bar, which
// keeps an 8px native resize frame on the left/right/bottom - visible as a
// thin border line. Subclass them so the client area covers the whole window
// (like the main window) and re-extend the DWM frame by 1px on top so the
// native drop shadow is kept.
std::unordered_map<HWND, WNDPROC>& UuSubWindowProcs() {
  static std::unordered_map<HWND, WNDPROC> procs;
  return procs;
}

LRESULT CALLBACK UuSubWindowProc(HWND hwnd, UINT message, WPARAM wparam,
                                 LPARAM lparam) {
  auto& procs = UuSubWindowProcs();
  auto it = procs.find(hwnd);
  if (it == procs.end()) {
    return DefWindowProc(hwnd, message, wparam, lparam);
  }
  WNDPROC original = it->second;
  if (message == WM_NCCALCSIZE && wparam) {
    // Normal state: no native frame at all, Flutter paints edge to edge.
    // Maximized state falls through to the plugin's handler, which keeps the
    // inset so the content is not clipped by the screen edges.
    if (!::IsZoomed(hwnd) && !::IsIconic(hwnd)) {
      MARGINS margins = {0, 0, 1, 0};
      DwmExtendFrameIntoClientArea(hwnd, &margins);
      return 0;
    }
  } else if (message == WM_NCDESTROY) {
    procs.erase(it);
  }
  return ::CallWindowProcW(original, hwnd, message, wparam, lparam);
}

void UuStyleSubWindow(HWND hwnd) {
  if (!hwnd || !::IsWindow(hwnd)) return;
  constexpr DWORD kDwmwaBorderColor = 34;
  constexpr COLORREF kDwmwaColorNone = 0xFFFFFFFE;
  DwmSetWindowAttribute(hwnd, kDwmwaBorderColor, &kDwmwaColorNone,
                        sizeof(kDwmwaColorNone));
  auto& procs = UuSubWindowProcs();
  if (procs.find(hwnd) != procs.end()) return;
  WNDPROC original = reinterpret_cast<WNDPROC>(::SetWindowLongPtrW(
      hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(UuSubWindowProc)));
  if (original) {
    procs[hwnd] = original;
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  g_runner_window_handle = GetHandle();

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

  flutter::MethodChannel<> channel(
    flutter_controller_->engine()->messenger(),
    "org.rustdesk.rustdesk/host",
    &flutter::StandardMethodCodec::GetInstance());

  channel.SetMethodCallHandler(
    [this](const flutter::MethodCall<>& call, std::unique_ptr<flutter::MethodResult<>> result) {
      if (call.method_name() == "quitApp") {
        allow_real_close_ = true;
        DestroyTrayIcon();
        result->Success(true);
        DestroyWindow(GetHandle());
        PostQuitMessage(0);
        return;
      }
      if (call.method_name() == "getAutoStart") {
        HKEY hKey = nullptr;
        bool enabled = false;
        if (RegOpenKeyExW(HKEY_CURRENT_USER,
                          L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                          0, KEY_READ, &hKey) == ERROR_SUCCESS) {
          DWORD type = 0;
          DWORD size = 0;
          if (RegQueryValueExW(hKey, L"RustDesk", nullptr, &type, nullptr,
                               &size) == ERROR_SUCCESS &&
              (type == REG_SZ || type == REG_EXPAND_SZ) && size > 2) {
            enabled = true;
          }
          RegCloseKey(hKey);
        }
        result->Success(enabled);
        return;
      }
      if (call.method_name() == "setAutoStart") {
        bool enable = false;
        bool start_minimized = false;
        if (call.arguments() &&
            std::holds_alternative<flutter::EncodableMap>(*call.arguments())) {
          const auto& args_map =
              std::get<flutter::EncodableMap>(*call.arguments());
          auto en_it = args_map.find(flutter::EncodableValue("enable"));
          if (en_it != args_map.end() &&
              std::holds_alternative<bool>(en_it->second)) {
            enable = std::get<bool>(en_it->second);
          }
          auto min_it = args_map.find(flutter::EncodableValue("minimized"));
          if (min_it != args_map.end() &&
              std::holds_alternative<bool>(min_it->second)) {
            start_minimized = std::get<bool>(min_it->second);
          }
        }
        HKEY hKey = nullptr;
        LSTATUS status = RegOpenKeyExW(
            HKEY_CURRENT_USER,
            L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", 0,
            KEY_SET_VALUE, &hKey);
        if (status != ERROR_SUCCESS) {
          result->Error("REG_OPEN_FAILED", "Failed to open Run registry key");
          return;
        }
        if (enable) {
          wchar_t exe_path[MAX_PATH] = {0};
          GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
          std::wstring cmd = L"\"" + std::wstring(exe_path) + L"\"";
          if (start_minimized) {
            cmd += L" --minimized";
          }
          status = RegSetValueExW(
              hKey, L"RustDesk", 0, REG_SZ,
              reinterpret_cast<const BYTE*>(cmd.c_str()),
              static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t)));
        } else {
          status = RegDeleteValueW(hKey, L"RustDesk");
          if (status == ERROR_FILE_NOT_FOUND) {
            status = ERROR_SUCCESS;
          }
        }
        RegCloseKey(hKey);
        result->Success(status == ERROR_SUCCESS);
        return;
      }
      if (call.method_name() == "setPreventSleep") {
        bool enable = false;
        if (call.arguments() &&
            std::holds_alternative<bool>(*call.arguments())) {
          enable = std::get<bool>(*call.arguments());
        } else if (call.arguments() &&
                   std::holds_alternative<flutter::EncodableMap>(
                       *call.arguments())) {
          const auto& args_map =
              std::get<flutter::EncodableMap>(*call.arguments());
          auto en_it = args_map.find(flutter::EncodableValue("enable"));
          if (en_it != args_map.end() &&
              std::holds_alternative<bool>(en_it->second)) {
            enable = std::get<bool>(en_it->second);
          }
        }
        EXECUTION_STATE state =
            enable ? (ES_CONTINUOUS | ES_SYSTEM_REQUIRED) : ES_CONTINUOUS;
        SetThreadExecutionState(state);
        result->Success(true);
        return;
      }
      if (call.method_name() == "getWallpaperPath") {
        wchar_t path[MAX_PATH] = {0};
        if (SystemParametersInfoW(SPI_GETDESKWALLPAPER, MAX_PATH, path, 0) &&
            path[0] != L'\0') {
          int len = WideCharToMultiByte(CP_UTF8, 0, path, -1, nullptr, 0,
                                        nullptr, nullptr);
          if (len > 1) {
            std::string utf8(len - 1, '\0');
            WideCharToMultiByte(CP_UTF8, 0, path, -1, &utf8[0], len - 1,
                                nullptr, nullptr);
            result->Success(utf8);
            return;
          }
        }
        result->Success(std::string());
        return;
      }
      if (call.method_name() == "setCmPopupMode") {
        HWND hwnd = GetHandle();
        if (hwnd) {
          LONG_PTR style = GetWindowLongPtr(hwnd, GWL_STYLE);
          style &= ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX |
                     WS_MAXIMIZEBOX | WS_SYSMENU | WS_BORDER);
          style |= WS_POPUP;
          SetWindowLongPtr(hwnd, GWL_STYLE, style);
          LONG_PTR ex_style = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
          ex_style &= ~WS_EX_APPWINDOW;
          ex_style |= WS_EX_TOOLWINDOW;
          SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex_style);
          // Clear any GDI region and enable per-pixel DWM alpha so Flutter draws
          // smooth GPU anti-aliased rounded corners & soft shadow.
          SetWindowRgn(hwnd, nullptr, FALSE);
          MARGINS margins = {-1, -1, -1, -1};
          DwmExtendFrameIntoClientArea(hwnd, &margins);
          SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                       SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                           SWP_FRAMECHANGED);
        }
        result->Success(true);
        return;
      }
      if (call.method_name() == "setCmWindowBounds") {
        HWND hwnd = GetHandle();
        if (hwnd && call.arguments() &&
            std::holds_alternative<flutter::EncodableMap>(
                *call.arguments())) {
          const auto& args_map =
              std::get<flutter::EncodableMap>(*call.arguments());
          auto w_it = args_map.find(flutter::EncodableValue("width"));
          auto h_it = args_map.find(flutter::EncodableValue("height"));
          if (w_it != args_map.end() && h_it != args_map.end() &&
              std::holds_alternative<double>(w_it->second) &&
              std::holds_alternative<double>(h_it->second)) {
            // The caller may dock right after minimizing (to raise the window).
            // A minimized window's rect is the off-screen iconic position, so
            // MonitorFromWindow would pick the wrong monitor and a pending
            // restore could overwrite our placement. Restore synchronously
            // first, then dock to the bottom-right of the monitor it is on.
            if (::IsIconic(hwnd)) {
              ::ShowWindow(hwnd, SW_RESTORE);
            }
            HMONITOR monitor =
                ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
            MONITORINFO info;
            info.cbSize = sizeof(MONITORINFO);
            if (!monitor || !::GetMonitorInfo(monitor, &info)) {
              POINT origin = {0, 0};
              monitor = ::MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
              info.cbSize = sizeof(MONITORINFO);
              if (!monitor || !::GetMonitorInfo(monitor, &info)) {
                result->Success(true);
                return;
              }
            }
            // Use the target monitor's DPI so the size stays correct when the
            // window moves across monitors with different scaling.
            UINT dpi = 0;
            HMODULE shcore = ::LoadLibraryW(L"shcore.dll");
            if (shcore) {
              using GetDpiForMonitorFn =
                  HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
              auto get_dpi_for_monitor = reinterpret_cast<GetDpiForMonitorFn>(
                  ::GetProcAddress(shcore, "GetDpiForMonitor"));
              UINT dpi_x = 0;
              UINT dpi_y = 0;
              // MDT_EFFECTIVE_DPI == 0
              if (get_dpi_for_monitor &&
                  SUCCEEDED(get_dpi_for_monitor(monitor, 0, &dpi_x, &dpi_y))) {
                dpi = dpi_x;
              }
              ::FreeLibrary(shcore);
            }
            if (!dpi) {
              HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
              if (user32) {
                using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
                auto get_dpi = reinterpret_cast<GetDpiForWindowFn>(
                    ::GetProcAddress(user32, "GetDpiForWindow"));
                if (get_dpi) {
                  dpi = get_dpi(hwnd);
                }
              }
            }
            double scale = dpi > 0 ? dpi / 96.0 : 1.0;
            int width = static_cast<int>(
                std::get<double>(w_it->second) * scale + 0.5);
            int height = static_cast<int>(
                std::get<double>(h_it->second) * scale + 0.5);
            int x = info.rcWork.right - width;
            int y = info.rcWork.bottom - height;
            if (x < info.rcWork.left) x = info.rcWork.left;
            if (y < info.rcWork.top) y = info.rcWork.top;
            ::SetWindowPos(hwnd, HWND_TOPMOST, x, y, width, height,
                           SWP_NOACTIVATE | SWP_SHOWWINDOW);
            // A late restore / placement message can move the window once
            // more; re-assert the docked rect if that happened.
            RECT rect = {0, 0, 0, 0};
            if (::GetWindowRect(hwnd, &rect)) {
              int dx = rect.left - x;
              int dy = rect.top - y;
              int dw = (rect.right - rect.left) - width;
              int dh = (rect.bottom - rect.top) - height;
              if (dx < 0) dx = -dx;
              if (dy < 0) dy = -dy;
              if (dw < 0) dw = -dw;
              if (dh < 0) dh = -dh;
              if (dx > 2 || dy > 2 || dw > 2 || dh > 2) {
                ::SetWindowPos(hwnd, HWND_TOPMOST, x, y, width, height,
                               SWP_NOACTIVATE | SWP_SHOWWINDOW);
              }
            }
          }
        }
        result->Success(true);
        return;
      }
      if (call.method_name() == "launchInstaller") {
        std::string path_utf8;
        std::string args_utf8 = "/S";
        if (call.arguments() &&
            std::holds_alternative<flutter::EncodableMap>(*call.arguments())) {
          const auto& args_map =
              std::get<flutter::EncodableMap>(*call.arguments());
          auto path_it = args_map.find(flutter::EncodableValue("path"));
          if (path_it != args_map.end() &&
              std::holds_alternative<std::string>(path_it->second)) {
            path_utf8 = std::get<std::string>(path_it->second);
          }
          auto args_it = args_map.find(flutter::EncodableValue("args"));
          if (args_it != args_map.end() &&
              std::holds_alternative<std::string>(args_it->second)) {
            args_utf8 = std::get<std::string>(args_it->second);
          }
        }
        if (path_utf8.empty()) {
          result->Error("INVALID_ARGS", "Installer path is empty");
          return;
        }
        std::wstring wpath = Utf8ToWide(path_utf8);
        std::wstring wargs = Utf8ToWide(args_utf8);
        std::wstring wdir;
        size_t slash = wpath.find_last_of(L"\\/");
        if (slash != std::wstring::npos) {
          wdir = wpath.substr(0, slash);
        }
        HINSTANCE exec_res = ShellExecuteW(
            GetHandle(), L"open", wpath.c_str(), wargs.c_str(),
            wdir.empty() ? nullptr : wdir.c_str(), SW_SHOWNORMAL);
        intptr_t code = reinterpret_cast<intptr_t>(exec_res);
        if (code <= 32) {
          result->Error("LAUNCH_FAILED",
                        "ShellExecuteW failed with code " +
                            std::to_string(code));
          return;
        }
        result->Success(true);
        return;
      }
      if (call.method_name() == "bumpMouse") {
        auto arguments = call.arguments();

        int dx = 0, dy = 0;

        if (std::holds_alternative<flutter::EncodableMap>(*arguments)) {
          auto argsMap = std::get<flutter::EncodableMap>(*arguments);

          auto dxIt = argsMap.find(flutter::EncodableValue("dx"));
          auto dyIt = argsMap.find(flutter::EncodableValue("dy"));

          if ((dxIt != argsMap.end()) && std::holds_alternative<int>(dxIt->second)) {
            dx = std::get<int>(dxIt->second);
          }
          if ((dyIt != argsMap.end()) && std::holds_alternative<int>(dyIt->second)) {
            dy = std::get<int>(dyIt->second);
          }
        } else if (std::holds_alternative<flutter::EncodableList>(*arguments)) {
          auto argsList = std::get<flutter::EncodableList>(*arguments);

          if ((argsList.size() >= 1) && std::holds_alternative<int>(argsList[0])) {
            dx = std::get<int>(argsList[0]);
          }
          if ((argsList.size() >= 2) && std::holds_alternative<int>(argsList[1])) {
            dy = std::get<int>(argsList[1]);
          }
        }

        bool succeeded = Win32Desktop::BumpMouse(dx, dy);

        result->Success(succeeded);
      }
    });

  DesktopMultiWindowSetWindowCreatedCallback([](void *controller) {
    auto *flutter_view_controller =
        reinterpret_cast<flutter::FlutterViewController *>(controller);
    auto *registry = flutter_view_controller->engine();
    TextureRgbaRendererPluginCApiRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("TextureRgbaRendererPlugin"));
    FlutterGpuTextureRendererPluginCApiRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("FlutterGpuTextureRendererPluginCApi"));
    if (flutter_view_controller->view()) {
      HWND view_hwnd = flutter_view_controller->view()->GetNativeWindow();
      HWND root_hwnd = view_hwnd ? ::GetAncestor(view_hwnd, GA_ROOT) : nullptr;
      if (root_hwnd && root_hwnd != g_runner_window_handle) {
        UuStyleSubWindow(root_hwnd);
      }
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // See the comment on kForceRedrawTimerId above.
  flutter_controller_->engine()->SetNextFrameCallback(
      [this]() { first_frame_rendered_ = true; });
  SetTimer(GetHandle(), kForceRedrawTimerId, kForceRedrawIntervalMs, nullptr);

  // On Windows 11+, hide the 1px DWM border line on every window (main and
  // session sub-windows) while keeping the native drop shadow.
  {
    constexpr DWORD kDwmwaBorderColor = 34;
    constexpr COLORREF kDwmwaColorNone = 0xFFFFFFFE;
    DwmSetWindowAttribute(GetHandle(), kDwmwaBorderColor, &kDwmwaColorNone,
                          sizeof(kDwmwaColorNone));
  }

  if (IsMainWindowProcess()) {
    taskbar_created_msg_ = RegisterWindowMessageW(L"TaskbarCreated");
    InitTrayIcon();
  }

  return true;
}

void FlutterWindow::InitTrayIcon() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = hwnd;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kTrayCallbackMessage;
  nid.hIcon = LoadIconW(GetModuleHandleW(nullptr),
                        MAKEINTRESOURCEW(IDI_APP_ICON));
  wcsncpy_s(nid.szTip, L"RustDesk", _TRUNCATE);
  if (Shell_NotifyIconW(NIM_ADD, &nid)) {
    tray_created_ = true;
  }
}

void FlutterWindow::DestroyTrayIcon() {
  if (!tray_created_) return;
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = GetHandle();
  nid.uID = kTrayIconId;
  Shell_NotifyIconW(NIM_DELETE, &nid);
  tray_created_ = false;
}

void FlutterWindow::RestoreMainWindow(HWND hwnd) {
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  } else {
    ShowWindow(hwnd, SW_SHOW);
  }
  SetForegroundWindow(hwnd);
}

void FlutterWindow::WriteTrayActionFlag(const char* action) {
  PWSTR local_app_data = nullptr;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr,
                                     &local_app_data)) &&
      local_app_data != nullptr) {
    std::wstring dir = std::wstring(local_app_data) + L"\\RustDesk";
    CoTaskMemFree(local_app_data);
    CreateDirectoryW(dir.c_str(), nullptr);
    std::wstring path = dir + L"\\tray_action.flag";
    std::ofstream ofs(path, std::ios::out | std::ios::trunc);
    if (ofs.is_open()) {
      ofs << action;
      ofs.close();
    }
  }
}

void FlutterWindow::ShowTrayMenu(HWND hwnd) {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kMenuTrayShow, L"\u663e\u793a\u4e3b\u754c\u9762");
  AppendMenuW(menu, MF_STRING, kMenuTrayLock, L"\u5b89\u5168\u9501\u5b9a");
  AppendMenuW(menu, MF_STRING, kMenuTrayHelp, L"\u5e2e\u52a9\u4e0e\u53cd\u9988");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuTrayUpdate, L"\u68c0\u67e5\u66f4\u65b0");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuTrayQuit, L"\u9000\u51fa");

  POINT pt;
  GetCursorPos(&pt);
  SetForegroundWindow(hwnd);
  UINT cmd = TrackPopupMenuEx(
      menu, TPM_RIGHTALIGN | TPM_BOTTOMALIGN | TPM_RETURNCMD | TPM_LEFTBUTTON,
      pt.x, pt.y, hwnd, nullptr);
  PostMessageW(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);

  switch (cmd) {
    case kMenuTrayShow:
      RestoreMainWindow(hwnd);
      break;
    case kMenuTrayLock:
      WriteTrayActionFlag("toggle_lock");
      break;
    case kMenuTrayHelp:
      RestoreMainWindow(hwnd);
      WriteTrayActionFlag("help");
      break;
    case kMenuTrayUpdate:
      RestoreMainWindow(hwnd);
      WriteTrayActionFlag("check_update");
      break;
    case kMenuTrayQuit:
      allow_real_close_ = true;
      DestroyTrayIcon();
      DestroyWindow(hwnd);
      PostQuitMessage(0);
      break;
    default:
      break;
  }
}

void FlutterWindow::OnDestroy() {
  DestroyTrayIcon();
  KillTimer(GetHandle(), kForceRedrawTimerId);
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

  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    tray_created_ = false;
    InitTrayIcon();
    return 0;
  }

  switch (message) {
    case WM_SYSCOMMAND:
      if (IsCmWindowProcess() && (wparam & 0xFFF0) == SC_MINIMIZE) {
        // A borderless tool window without a taskbar button collapses into a
        // visible 160x28 stub at the bottom-left corner when minimized. Hide
        // it instead; showing it later returns it to its docked position.
        ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      break;
    case WM_CLOSE:
      if (tray_created_ && !allow_real_close_) {
        ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      break;
    case kTrayCallbackMessage:
      if (lparam == WM_LBUTTONUP || lparam == WM_RBUTTONUP ||
          lparam == WM_CONTEXTMENU) {
        ShowTrayMenu(hwnd);
        return 0;
      } else if (lparam == WM_LBUTTONDBLCLK) {
        RestoreMainWindow(hwnd);
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_TIMER:
      if (wparam == kForceRedrawTimerId) {
        if (!flutter_controller_) {
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (first_frame_rendered_) {
          // A frame was generated, which does not mean it was presented: if a
          // resize was pending, the gate rejected it (see the comment on
          // kForceRedrawTimerId). One child refresh guarantees a present at the
          // current size. Unconditional because gating it bought nothing: the
          // WM_SIZE that CreateWindow() sends already arrives before the first
          // frame, so the flag this used to check was always set by the time we
          // got here. Doing it unconditionally is safe either way - at worst it
          // is one extra nudge, and it is cheap once the engine is running.
          ForceChildRefresh(flutter_controller_->view()->GetNativeWindow());
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (++force_redraw_tries_ > kForceRedrawMaxTries) {
          // Not std::cerr: the runner only attaches a console when started from
          // one or under a debugger (see main.cpp), and this fires on end-user
          // machines. OutputDebugString is readable with DebugView there.
          OutputDebugStringA(
              "rustdesk: Flutter window did not render its first frame, "
              "giving up.\n");
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (force_redraw_tries_ <= kForceRedrawCheapTries) {
          flutter_controller_->ForceRedraw();
        } else {
          ForceChildRefresh(flutter_controller_->view()->GetNativeWindow());
        }
        return 0;
      }
      break;
    case WM_SHOWWINDOW:
      // A window created hidden (e.g. the connection manager) may be shown
      // long after the creation-time force-redraw timer has given up, and
      // FancyZones moves windows exactly when they are shown. Re-arm the
      // protection if the first frame still hasn't been rendered by now (see
      // kForceRedrawTimerId).
      if (wparam == TRUE && !first_frame_rendered_ && flutter_controller_) {
        force_redraw_tries_ = 0;
        SetTimer(hwnd, kForceRedrawTimerId, kForceRedrawIntervalMs, nullptr);
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
