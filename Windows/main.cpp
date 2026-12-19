#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#include "Renderer.hpp"
#include <chrono>
#include <filesystem>
#include <fstream>
#include <shellapi.h>
#include <windows.h>
#include <wtsapi32.h>

namespace fs = std::filesystem;
using namespace astra;
constexpr UINT TRAY = WM_APP + 2;
constexpr UINT RESET = WM_APP + 3;
constexpr UINT TICK = 1;
constexpr wchar_t CONTROL[] = L"Astra.Controller.01";
constexpr wchar_t SKY[] = L"Astra.Sky.01";
enum Action {
  Pause = 1,
  Preview,
  Attach,
  Edit,
  Reload,
  Power,
  Log,
  Quit,
  Rate12,
  Rate16,
  Rate24,
  Settings
};
struct Display {
  Rect r;
  bool primary;
};
static std::vector<Display> displays;
static Scene scene;
static Renderer renderer;
static HWND controller = nullptr, wall = nullptr;
static UINT taskbar;
static NOTIFYICONDATAW icon{};
static fs::path configPath, logPath;
static bool preview = false, paused = false, batterySaver = false,
            locked = false, ready = false, resetting = false;
static int fps = 16;
static ULONGLONG previous = 0;

void record(const std::string &msg) {
  std::ofstream out(logPath, std::ios::app);
  out << GetTickCount64() << " " << msg << "\n";
}
void report(const std::exception &e) {
  record(e.what());
  MessageBoxA(nullptr, e.what(), "Astra - Windows preview",
              MB_OK | MB_ICONERROR);
}
void readConfig() {
  std::ifstream in(configPath);
  if (in)
    scene.cfg = Config::parse(nlohmann::json::parse(in));
  else {
    Resource defaults(103);
    if (!fs::exists(configPath)) {
      std::ofstream out(configPath, std::ios::binary);
      if (!out.write((char *)defaults.bytes, defaults.length))
        record("Read-only folder. Using built-in settings.");
    }
    scene.cfg = Config{};
  }
  scene.next = scene.time;
  record("Loaded settings");
}
BOOL CALLBACK collect(HMONITOR monitor, HDC, LPRECT, LPARAM) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (GetMonitorInfoW(monitor, &info)) {
    auto r = info.rcMonitor;
    displays.push_back({{int(r.left), int(r.top), int(r.right - r.left),
                         int(r.bottom - r.top)},
                        bool(info.dwFlags & MONITORINFOF_PRIMARY)});
  }
  return TRUE;
}
struct Host {
  HWND parent = nullptr, icons = nullptr;
};
BOOL CALLBACK findWorker(HWND hwnd, LPARAM arg) {
  if (FindWindowExW(hwnd, nullptr, L"SHELLDLL_DefView", nullptr)) {
    HWND sibling = FindWindowExW(nullptr, hwnd, L"WorkerW", nullptr);
    if (sibling) {
      reinterpret_cast<Host *>(arg)->parent = sibling;
      return FALSE;
    }
  }
  return TRUE;
}
Host desktop() {
  HWND prog = FindWindowW(L"Progman", nullptr);
  if (!prog)
    return {};
  DWORD_PTR reply = 0;
  // Explorer's wallpaper host is not a public API. Never attach above the icon
  // view.
  SendMessageTimeoutW(prog, 0x052C, 0xD, 0, SMTO_ABORTIFHUNG, 750, &reply);
  SendMessageTimeoutW(prog, 0x052C, 0xD, 1, SMTO_ABORTIFHUNG, 750, &reply);
  Host h;
  HWND icons = FindWindowExW(prog, nullptr, L"SHELLDLL_DefView", nullptr);
  if (icons &&
      (GetWindowLongPtrW(prog, GWL_EXSTYLE) & WS_EX_NOREDIRECTIONBITMAP ||
       FindWindowExW(prog, nullptr, L"WorkerW", nullptr))) {
    record("Explorer host: raised Progman");
    return {prog, icons};
  }
  EnumWindows(findWorker, (LPARAM)&h);
  if (!h.parent) {
    SendMessageTimeoutW(prog, 0x052C, 0, 0, SMTO_ABORTIFHUNG, 750, &reply);
    EnumWindows(findWorker, (LPARAM)&h);
  }
  if (h.parent)
    record("Explorer host: WorkerW");
  return h;
}
void draw(HDC dc, HWND wnd) {
  if (renderer.pixels.empty())
    return;
  BITMAPINFO info{};
  auto &b = info.bmiHeader;
  b.biSize = sizeof(b);
  b.biWidth = scene.width;
  b.biHeight = -scene.height;
  b.biPlanes = 1;
  b.biBitCount = 32;
  b.biCompression = BI_RGB;
  SetStretchBltMode(dc, COLORONCOLOR);
  auto blit = [&](Rect dst, Rect src) {
    StretchDIBits(dc, dst.x, dst.y, dst.w, dst.h, src.x, src.y, src.w, src.h,
                  renderer.pixels.data(), &info, DIB_RGB_COLORS, SRCCOPY);
  };
  if (preview) {
    RECT r{};
    GetClientRect(wnd, &r);
    blit({0, 0, int(r.right), int(r.bottom)},
         {0, 0, scene.width, scene.height});
  } else {
    for (size_t i = 0; i < displays.size(); ++i) {
      auto r = displays[i].r;
      r.x -= GetSystemMetrics(SM_XVIRTUALSCREEN);
      r.y -= GetSystemMetrics(SM_YVIRTUALSCREEN);
      blit(r, scene.slices[i]);
    }
  }
}
LRESULT CALLBACK surfaceProc(HWND wnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
  case WM_PAINT: {
    PAINTSTRUCT ps;
    HDC dc = BeginPaint(wnd, &ps);
    if (ready)
      draw(dc, wnd);
    EndPaint(wnd, &ps);
    return 0;
  }
  case WM_ERASEBKGND:
    return 1;
  case WM_NCHITTEST:
    if (!preview)
      return HTTRANSPARENT;
    break;
  case WM_CLOSE:
    PostMessageW(controller, WM_CLOSE, 0, 0);
    return 0;
  case WM_RBUTTONUP:
    if (preview)
      PostMessageW(controller, TRAY, 1, WM_RBUTTONUP);
    return 0;
  case WM_KEYDOWN:
    if (preview && wp == VK_ESCAPE)
      PostMessageW(controller, WM_CLOSE, 0, 0);
    return 0;
  }
  return DefWindowProcW(wnd, msg, wp, lp);
}
// Some Explorer builds reject a layered child created directly under Progman.
// Retry with a hidden, already layered surface and attach it before showing it.
HWND attachSurface(Host host, bool staged) {
  const int w = GetSystemMetrics(SM_CXVIRTUALSCREEN),
            h = GetSystemMetrics(SM_CYVIRTUALSCREEN);
  POINT pos{GetSystemMetrics(SM_XVIRTUALSCREEN),
            GetSystemMetrics(SM_YVIRTUALSCREEN)};
  MapWindowPoints(nullptr, host.parent, &pos, 1);
  DWORD ex = WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW;
  if (host.icons)
    ex |= WS_EX_LAYERED;
  record(staged ? "Attachment: staged SetParent" : "Attachment: direct child");
  SetLastError(ERROR_SUCCESS);
  HWND surface = CreateWindowExW(
      ex, SKY, L"Astra", (staged ? WS_POPUP : WS_CHILD) | WS_CLIPSIBLINGS, 0, 0,
      w, h, staged ? nullptr : host.parent, nullptr, GetModuleHandleW(nullptr),
      nullptr);
  auto failed = [&](const char *step, DWORD error) -> HWND {
    record(std::string(step) + " failed, Win32=" + std::to_string(error));
    if (surface)
      DestroyWindow(surface);
    return nullptr;
  };
  if (!surface)
    return failed("CreateWindowEx", GetLastError());
  if (host.icons) {
    auto style = GetWindowLongPtrW(surface, GWL_EXSTYLE);
    if (!(style & WS_EX_LAYERED))
      return failed("Layered style missing", 0);
    SetLastError(ERROR_SUCCESS);
    if (!SetLayeredWindowAttributes(surface, 0, 255, LWA_ALPHA))
      return failed("SetLayeredWindowAttributes", GetLastError());
  }
  if (staged) {
    auto style = GetWindowLongPtrW(surface, GWL_STYLE);
    SetLastError(ERROR_SUCCESS);
    if (!SetWindowLongPtrW(surface, GWL_STYLE,
                           (style & ~WS_POPUP) | WS_CHILD) &&
        GetLastError())
      return failed("SetWindowLongPtr", GetLastError());
    SetLastError(ERROR_SUCCESS);
    SetParent(surface, host.parent);
    DWORD error = GetLastError();
    if (GetParent(surface) != host.parent)
      return failed("SetParent", error);
  }
  if (host.icons && GetParent(host.icons) != host.parent)
    return failed("Icon view changed parent", 0);
  SetLastError(ERROR_SUCCESS);
  if (!SetWindowPos(surface, host.icons ? host.icons : HWND_BOTTOM, pos.x,
                    pos.y, w, h, SWP_NOACTIVATE | SWP_FRAMECHANGED))
    return failed("SetWindowPos", GetLastError());
  if (GetParent(surface) != host.parent)
    return failed("Unexpected parent", 0);
  record("Desktop attachment succeeded");
  return surface;
}

void resetWall(bool windowed) {
  ready = false;
  if (wall && IsWindow(wall))
    DestroyWindow(wall);
  wall = nullptr;
  Host host = windowed ? Host{} : desktop();
  preview = windowed;
  if (!preview) {
    if (host.parent) {
      wall = attachSurface(host, false);
      if (!wall)
        wall = attachSurface(host, true);
    } else
      record("No Explorer wallpaper host");
    if (!wall) {
      record("Attachment unavailable. Waiting for Apply to Desktop.");
      NOTIFYICONDATAW notice = icon;
      notice.uFlags = NIF_INFO;
      notice.dwInfoFlags = NIIF_WARNING;
      wcscpy_s(notice.szInfoTitle, L"Astra could not attach to Explorer");
      wcscpy_s(
          notice.szInfo,
          L"Use the tray icon to retry Apply to Desktop or open View Log.");
      Shell_NotifyIconW(NIM_MODIFY, &notice);
      return;
    }
  }
  displays.clear();
  if (preview) {
    record("Windowed preview requested");
    wall = CreateWindowExW(
        0, SKY, L"Astra  |  Preview  -  Right-click for controls",
        WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 920, 540, nullptr,
        nullptr, GetModuleHandleW(nullptr), nullptr);
    displays.push_back({{0, 0, 900, 500}, true});
  } else {
    EnumDisplayMonitors(nullptr, nullptr, collect, 0);
    std::stable_sort(displays.begin(), displays.end(),
                     [](auto a, auto b) { return a.primary > b.primary; });
  }
  if (!wall || displays.empty())
    throw std::runtime_error("Unable to create the wallpaper surface");
  std::vector<Rect> bounds;
  for (auto display : displays) {
    auto r = display.r;
    bounds.push_back(r);
    record("Display " + std::to_string(r.x) + "," + std::to_string(r.y) + " " +
           std::to_string(r.w) + "x" + std::to_string(r.h));
  }
  scene.layout(bounds);
  renderer.render(scene.tick(0));
  previous = GetTickCount64();
  ready = true;
  ShowWindow(wall, preview ? SW_SHOW : SW_SHOWNOACTIVATE);
  if (!preview) {
    RECT bounds{};
    GetWindowRect(wall, &bounds);
    record("Wallpaper bounds " + std::to_string(bounds.left) + "," +
           std::to_string(bounds.top) + " " +
           std::to_string(bounds.right - bounds.left) + "x" +
           std::to_string(bounds.bottom - bounds.top) +
           " visible=" + std::to_string(IsWindowVisible(wall)));
  }
  InvalidateRect(wall, nullptr, FALSE);
  UpdateWindow(wall);
}
#include "Settings.hpp"
void menu() {
  HMENU m = CreatePopupMenu();
  auto add = [&](int cmd, const wchar_t *text, bool marked = false) {
    AppendMenuW(m, MF_STRING | (marked ? MF_CHECKED : 0), cmd, text);
  };
  AppendMenuW(m, MF_DISABLED | MF_GRAYED, 0,
              renderer.software ? L"Astra   /   Software"
                                : L"Astra   /   Direct3D 11");
  add(Settings, L"Settings...");
  SetMenuDefaultItem(m, Settings, FALSE);
  add(Pause, paused ? L"Resume" : L"Pause");
  add(Attach,
      (!ready || preview) ? L"Apply to Desktop" : L"Reconnect to Desktop");
  add(Preview, L"Windowed Preview", preview);
  AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
  add(Rate12, L"12 fps", fps == 12);
  add(Rate16, L"16 fps", fps == 16);
  add(Rate24, L"24 fps", fps == 24);
  add(Power, L"Pause on Battery", batterySaver);
  AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
  add(Edit, L"Edit config.json");
  add(Reload, L"Reload Configuration");
  add(Log, L"View Log");
  add(Quit, L"Quit Astra");
  POINT pt;
  GetCursorPos(&pt);
  SetForegroundWindow(controller);
  int id = TrackPopupMenu(m, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, 0,
                          controller, nullptr);
  DestroyMenu(m);
  PostMessageW(controller, WM_NULL, 0, 0);
  if (id == Settings)
    panel::show();
  else if (id == Quit)
    PostMessageW(controller, WM_CLOSE, 0, 0);
  else if (id == Pause)
    paused = !paused;
  else if (id == Preview || id == Attach)
    PostMessageW(controller, RESET, id == Preview, 0);
  else if (id == Power)
    batterySaver = !batterySaver;
  else if (id == Reload) {
    readConfig();
    if (panel::window) {
      panel::model.cfg = scene.cfg;
      panel::sync(panel::window);
    }
    if (ready) {
      renderer.render(scene.tick(0));
      InvalidateRect(wall, nullptr, FALSE);
    }
  } else if (id == Edit || id == Log) {
    auto path = (id == Edit ? configPath : logPath).wstring();
    wchar_t sys[MAX_PATH];
    GetSystemDirectoryW(sys, MAX_PATH);
    auto exe = std::wstring(sys) + L"\\notepad.exe";
    ShellExecuteW(nullptr, L"open", exe.c_str(), (L"\"" + path + L"\"").c_str(),
                  nullptr, SW_SHOWNORMAL);
  } else if (id >= Rate12 && id <= Rate24)
    fps = id == Rate12 ? 12 : id == Rate16 ? 16 : 24;
}
bool covered() {
  if (preview)
    return IsIconic(wall);
  HWND fg = GetForegroundWindow();
  RECT r;
  if (!fg || fg == GetShellWindow() || !GetWindowRect(fg, &r))
    return false;
  wchar_t cls[128]{};
  GetClassNameW(fg, cls, 128);
  if (!wcscmp(cls, L"WorkerW") || !wcscmp(cls, L"Progman"))
    return false;
  for (auto d : displays) {
    auto a = d.r;
    if (r.left > a.x || r.top > a.y || r.right < a.x + a.w ||
        r.bottom < a.y + a.h)
      return false;
  }
  return true;
}
void tick() {
  if (!ready || resetting)
    return;
  if (!IsWindow(wall)) {
    ready = false;
    SetTimer(controller, 2, 1000, nullptr);
    return;
  }
  SYSTEM_POWER_STATUS status{};
  bool onBattery =
      batterySaver && GetSystemPowerStatus(&status) && status.ACLineStatus == 0;
  bool stop = paused || locked || onBattery || covered();
  auto now = GetTickCount64();
  if (!stop) {
    renderer.render(scene.tick(min(.15f, (now - previous) / 1000.f)));
    InvalidateRect(wall, nullptr, FALSE);
    UpdateWindow(wall);
  }
  previous = now;
  SetTimer(controller, TICK, stop ? 500 : 1000 / fps, nullptr);
}
LRESULT CALLBACK controlProc(HWND wnd, UINT msg, WPARAM wp, LPARAM lp) {
  try {
    if (msg == taskbar && taskbar) {
      Shell_NotifyIconW(NIM_ADD, &icon);
      SetTimer(wnd, 2, 900, nullptr);
      return 0;
    }
    switch (msg) {
    case WM_DISPLAYCHANGE:
      SetTimer(wnd, 2, 800, nullptr);
      return 0;
    case WM_WTSSESSION_CHANGE:
      if (wp == WTS_SESSION_LOCK)
        locked = true;
      if (wp == WTS_SESSION_UNLOCK)
        locked = false;
      return 0;
    case WM_TIMER:
      if (wp == 2) {
        KillTimer(wnd, 2);
        PostMessageW(wnd, RESET, preview, 0);
      } else if (wp == TICK)
        tick();
      return 0;
    case RESET:
      if (!resetting) {
        resetting = true;
        resetWall(wp != 0);
        resetting = false;
      }
      return 0;
    case TRAY:
      if (lp == WM_RBUTTONUP || lp == WM_LBUTTONUP)
        menu();
      return 0;
    case WM_CLOSE:
      DestroyWindow(wnd);
      return 0;
    case WM_DESTROY:
      ready = false;
      if (panel::window)
        DestroyWindow(panel::window);
      Shell_NotifyIconW(NIM_DELETE, &icon);
      WTSUnRegisterSessionNotification(wnd);
      if (IsWindow(wall))
        DestroyWindow(wall);
      PostQuitMessage(0);
      return 0;
    }
  } catch (const std::exception &e) {
    if (msg != TRAY) {
      ready = false;
      KillTimer(wnd, TICK);
      PostMessageW(wnd, WM_CLOSE, 0, 0);
    }
    report(e);
    return 0;
  }
  return DefWindowProcW(wnd, msg, wp, lp);
}
int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR args, int) {
  auto old = FindWindowW(CONTROL, nullptr);
  if (old) {
    PostMessageW(old, RESET, wcsstr(args, L"--preview") != nullptr, 0);
    return 0;
  }
  try {
    std::wstring path(32768, 0);
    path.resize(GetModuleFileNameW(nullptr, path.data(), DWORD(path.size())));
    auto dir = fs::path(path).parent_path();
    configPath = dir / L"config.json";
    logPath = dir / L"Astra.log";
    std::ofstream(logPath) << "Astra Windows x64 preview 0.2.0\n";
    try {
      readConfig();
    } catch (const std::exception &e) {
      report(e);
    }
    renderer.init();
    record(renderer.software ? "Direct3D 11 WARP" : "Direct3D 11 hardware");
    if (renderer.software)
      fps = 12;
    taskbar = RegisterWindowMessageW(L"TaskbarCreated");
    WNDCLASSW c{};
    c.hInstance = instance;
    c.lpfnWndProc = controlProc;
    c.lpszClassName = CONTROL;
    RegisterClassW(&c);
    c.lpfnWndProc = surfaceProc;
    c.lpszClassName = SKY;
    c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    RegisterClassW(&c);
    controller = CreateWindowW(CONTROL, L"Astra controls", WS_POPUP, 0, 0, 0, 0,
                               nullptr, nullptr, instance, nullptr);
    if (!controller)
      throw std::runtime_error("Could not create tray controller");
    icon.cbSize = sizeof(icon);
    icon.hWnd = controller;
    icon.uID = 1;
    icon.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
    icon.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(104));
    if (!icon.hIcon)
      icon.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
    icon.uCallbackMessage = TRAY;
    wcscpy_s(icon.szTip, L"Astra - click for controls");
    if (!Shell_NotifyIconW(NIM_ADD, &icon))
      throw std::runtime_error("Could not create the Astra tray icon");
    WTSRegisterSessionNotification(controller, NOTIFY_FOR_THIS_SESSION);
    resetWall(wcsstr(args, L"--preview") != nullptr);
    SetTimer(controller, TICK, 1000 / fps, nullptr);
    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
      if (panel::window && IsDialogMessageW(panel::window, &msg))
        continue;
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }
    return 0;
  } catch (const std::exception &e) {
    if (controller)
      DestroyWindow(controller);
    report(e);
    return 1;
  }
}
