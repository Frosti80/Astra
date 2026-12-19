#pragma once
#include <commctrl.h>
#include <commdlg.h>
#include <memory>

namespace panel {
static HWND window;
static Scene model;
static std::unique_ptr<Renderer> gpu;
static COLORREF custom[16]{};
static COLORREF rgb(Vec c) {
  return RGB(lround(c.x * 255), lround(c.y * 255), lround(c.z * 255));
}
static std::wstring name(Vec c) {
  if (!c.w)
    return L"Original";
  wchar_t s[10];
  auto col = rgb(c);
  swprintf_s(s, L"#%02X%02X%02X", GetRValue(col), GetGValue(col),
             GetBValue(col));
  return s;
}
static void save() {
  auto &c = model.cfg;
  auto j = encode(c);
  auto parsed = Config::parse(j);
  auto tmp = configPath;
  tmp += L".tmp";
  std::ofstream out(tmp);
  out << j.dump(2) << "\n";
  out.close();
  if (!out || !MoveFileExW(tmp.c_str(), configPath.c_str(),
                           MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
    throw std::runtime_error(
        "Cannot save config.json. Extract Astra to a writable folder.");
  scene.cfg = parsed;
  scene.next = scene.time;
  if (ready) {
    renderer.render(scene.tick(0));
    InvalidateRect(wall, nullptr, FALSE);
  }
}
static void percent(HWND h, int i, int value) {
  SetDlgItemTextW(h, 220 + i, (std::to_wstring(value) + L"%").c_str());
}
static void sync(HWND h) {
  auto &c = model.cfg;
  SendDlgItemMessageW(h, 204, CB_SETCURSEL, int(c.stars.z), 0);
  SendDlgItemMessageW(h, 205, CB_SETCURSEL,
                      c.frequency == 1  ? 1
                      : c.frequency < 1 ? 0
                                        : 2,
                      0);
  CheckDlgButton(h, 206, c.stars.w ? BST_CHECKED : BST_UNCHECKED);
  for (int i = 0; i < 7; i++) {
    int pos = lround(slider(c, i) * 100);
    SendDlgItemMessageW(h, 210 + i, TBM_SETPOS, TRUE, pos);
    percent(h, i, pos);
  }
  model.flights.clear();
  model.next = model.time;
  InvalidateRect(h, nullptr, TRUE);
  for (int id : {202, 203})
    InvalidateRect(GetDlgItem(h, id), nullptr, TRUE);
}
static void paint(DRAWITEMSTRUCT &d) {
  RECT r = d.rcItem;
  HDC dc = d.hDC;
  if (d.CtlID == 201) {
    if (!gpu || gpu->pixels.empty())
      return;
    BITMAPINFO b{};
    auto &hdr = b.bmiHeader;
    hdr.biSize = sizeof(hdr);
    hdr.biWidth = model.width;
    hdr.biHeight = -model.height;
    hdr.biPlanes = 1;
    hdr.biBitCount = 32;
    SetStretchBltMode(dc, COLORONCOLOR);
    StretchDIBits(dc, 0, 0, r.right, r.bottom, 0, 0, model.width, model.height,
                  gpu->pixels.data(), &b, DIB_RGB_COLORS, SRCCOPY);
    return;
  }
  Vec tint = d.CtlID == 202 ? model.cfg.starTint : model.cfg.galaxyTint;
  FillRect(dc, &r, GetSysColorBrush(COLOR_BTNFACE));
  DrawEdge(dc, &r, d.itemState & ODS_SELECTED ? EDGE_SUNKEN : EDGE_RAISED,
           BF_RECT);
  InflateRect(&r, -5, -5);
  RECT square = r;
  square.right = square.left + r.bottom - r.top;
  HBRUSH brush = CreateSolidBrush(tint.w ? rgb(tint) : RGB(131, 76, 255));
  FillRect(dc, &square, brush);
  DeleteObject(brush);
  r.left = square.right + 4;
  SetBkMode(dc, TRANSPARENT);
  SetTextColor(dc, GetSysColor(COLOR_BTNTEXT));
  DrawTextW(dc, name(tint).c_str(), -1, &r,
            DT_CENTER | DT_SINGLELINE | DT_VCENTER);
  if (d.itemState & ODS_FOCUS)
    DrawFocusRect(dc, &r);
}
static INT_PTR CALLBACK proc(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
  try {
    auto &c = model.cfg;
    switch (msg) {
    case WM_INITDIALOG: {
      window = h;
      SendMessageW(h, WM_SETICON, ICON_SMALL, (LPARAM)icon.hIcon);
      model.layout({{0, 0, 480, 160}});
      c = scene.cfg;
      gpu = std::make_unique<Renderer>(renderer);
      for (auto s :
           {L"Nitrogen-Rich Air - Blue-Violet", L"Neon - Orange",
            L"Argon - Lavender", L"Hydrogen - Pink", L"Oxygen - Green"})
        SendDlgItemMessageW(h, 204, CB_ADDSTRING, 0, (LPARAM)s);
      for (auto s : {L"Low", L"Medium", L"High"})
        SendDlgItemMessageW(h, 205, CB_ADDSTRING, 0, (LPARAM)s);
      int hi[] = {150, 200, 200, 250, 250, 300, 200};
      for (int i = 0; i < 7; i++)
        SendDlgItemMessageW(h, 210 + i, TBM_SETRANGE, FALSE,
                            MAKELONG(i ? 0 : 50, hi[i]));
      sync(h);
      gpu->render(model.tick(0));
      SetTimer(h, 1, 63, nullptr);
      return TRUE;
    }
    case WM_TIMER:
      if (!locked && !IsIconic(h) && gpu) {
        gpu->render(model.tick(.063f));
        InvalidateRect(GetDlgItem(h, 201), nullptr, FALSE);
      }
      return TRUE;
    case WM_DRAWITEM:
      paint(*(DRAWITEMSTRUCT *)lp);
      return TRUE;
    case WM_HSCROLL: {
      int i = GetDlgCtrlID((HWND)lp) - 210;
      if (i >= 0 && i < 7) {
        int v = SendMessageW((HWND)lp, TBM_GETPOS, 0, 0);
        slider(c, i) = v / 100.f;
        percent(h, i, v);
        if (i < 3 && LOWORD(wp) == TB_ENDTRACK) {
          model.flights.clear();
          model.next = model.time;
          model.untilFast = 0;
        }
      }
      return TRUE;
    }
    case WM_COMMAND: {
      int id = LOWORD(wp);
      if (id == IDCANCEL) {
        DestroyWindow(h);
        return TRUE;
      }
      if (id == IDOK || id == 231) {
        save();
        if (id == IDOK)
          DestroyWindow(h);
        return TRUE;
      }
      if (id == 230) {
        c = Config{};
        sync(h);
        return TRUE;
      }
      if (id == 206) {
        c.stars.w = IsDlgButtonChecked(h, 206) == BST_CHECKED;
        return TRUE;
      }
      if ((id == 204 || id == 205) && HIWORD(wp) == CBN_SELCHANGE) {
        int index = SendDlgItemMessageW(h, id, CB_GETCURSEL, 0, 0);
        if (index >= 0) {
          if (id == 204)
            c.stars.z = float(index);
          else {
            c.frequency = index == 0 ? .5f : index == 1 ? 1.f : 2.f;
            model.next = model.time;
          }
        }
        return TRUE;
      }
      if (id == 202 || id == 203) {
        Vec &v = id == 202 ? c.starTint : c.galaxyTint;
        CHOOSECOLORW pick{};
        pick.lStructSize = sizeof(pick);
        pick.hwndOwner = h;
        pick.lpCustColors = custom;
        pick.rgbResult = v.w ? rgb(v) : RGB(131, 76, 255);
        pick.Flags = CC_FULLOPEN | CC_RGBINIT;
        if (ChooseColorW(&pick)) {
          auto color = pick.rgbResult;
          v = {GetRValue(color) / 255.f, GetGValue(color) / 255.f,
               GetBValue(color) / 255.f, 1};
          InvalidateRect(GetDlgItem(h, id), nullptr, TRUE);
        }
        return TRUE;
      }
      break;
    }
    case WM_CLOSE:
      DestroyWindow(h);
      return TRUE;
    case WM_DESTROY:
      KillTimer(h, 1);
      gpu.reset();
      window = nullptr;
      return TRUE;
    }
  } catch (const std::exception &e) {
    if (msg != WM_COMMAND)
      KillTimer(h, 1);
    report(e);
    return TRUE;
  }
  return FALSE;
}
static void show() {
  if (!window) {
    INITCOMMONCONTROLSEX init{sizeof(init), ICC_BAR_CLASSES};
    InitCommonControlsEx(&init);
    if (!CreateDialogParamW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(200),
                            nullptr, proc, 0))
      throw std::runtime_error("Could not open Settings: " +
                               std::to_string(GetLastError()));
  }
  ShowWindow(window, SW_RESTORE);
  SetForegroundWindow(window);
}
} // namespace panel
