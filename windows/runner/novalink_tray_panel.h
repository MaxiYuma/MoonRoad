#pragma once

#include <windows.h>
#include <windowsx.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <memory>
#include <string>
#include <variant>
#include "resource.h"
#include "novalink_tray_selection.h"

#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "user32.lib")

// UI-only popup on the runner's platform thread. No network/process operations.
class MoonRoadTrayPanel final {
 public:
  static void Attach(flutter::BinaryMessenger* messenger) {
    auto& panel = Instance();
    panel.channel_ = std::make_unique<Channel>(messenger, "moonroad/tray_panel",
        &flutter::StandardMethodCodec::GetInstance());
    panel.channel_->SetMethodCallHandler([&panel](const auto& call, auto result) {
      if (call.method_name() == "hide") {
        panel.Close(false);
        result->Success(flutter::EncodableValue(true));
        return;
      }
      if (call.method_name() != "show" && call.method_name() != "update" &&
          call.method_name() != "selectionDone") {
        result->NotImplemented();
        return;
      }
      const auto* args = call.arguments();
      const auto* map = args ? std::get_if<flutter::EncodableMap>(args) : nullptr;
      if (!map) { result->Error("bad_snapshot", "Expected snapshot"); return; }
      const auto old_revision = panel.RawText("profileRevision");
      panel.data_ = *map;
      if (old_revision != panel.RawText("profileRevision")) {
        panel.page_ = 0;
        panel.pressed_ = panel.hover_ = panel.keyboard_ = -1;
      }
      if (call.method_name() == "selectionDone") {
        panel.pending_ = false;
        panel.SetView(View::Main);
      }
      if (call.method_name() == "show") {
        result->Success(flutter::EncodableValue(panel.Show()));
      } else {
        const bool visible = panel.Visible();
        if (visible) InvalidateRect(panel.hwnd_, nullptr, FALSE);
        result->Success(flutter::EncodableValue(visible));
      }
    });
  }
  static void Detach() {
    auto& panel = Instance();
    panel.Close(false);
    if (panel.hwnd_) DestroyWindow(panel.hwnd_);
    if (panel.channel_) panel.channel_->SetMethodCallHandler(nullptr);
    panel.channel_.reset();
  }

 private:
  using Channel = flutter::MethodChannel<flutter::EncodableValue>;
  static MoonRoadTrayPanel& Instance() { static MoonRoadTrayPanel panel; return panel; }
  static constexpr wchar_t kClass[] = L"MoonRoad.TrayPanel.2";
  static constexpr int kWidth = 324, kHeight = 368;
  HWND hwnd_ = nullptr;
  std::unique_ptr<Channel> channel_;
  flutter::EncodableMap data_;
  int width_ = kWidth, height_ = kHeight;
  int hover_ = -1, pressed_ = -1, keyboard_ = -1;
  using View = MoonRoadTraySelection::View;
  View view_ = View::Main;
  int page_ = 0;
  bool pending_ = false;
  bool opening_ = false, closing_ = false, outside_armed_ = false;

  static std::wstring Wide(const std::string& text) {
    if (text.empty()) return {};
    const int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
        static_cast<int>(text.size()), nullptr, 0);
    if (n <= 0) return {};
    std::wstring value(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
        static_cast<int>(text.size()), value.data(), n);
    return value;
  }
  std::string RawText(const char* key) const {
    const auto it = data_.find(flutter::EncodableValue(std::string(key)));
    if (it == data_.end()) return {};
    const auto* value = std::get_if<std::string>(&it->second);
    return value ? *value : std::string();
  }
  std::wstring Text(const char* key) const { return Wide(RawText(key)); }
  const flutter::EncodableList* List(const char* key) const {
    const auto it = data_.find(flutter::EncodableValue(std::string(key)));
    return it == data_.end() ? nullptr : std::get_if<flutter::EncodableList>(&it->second);
  }
  int ProfileCount() const {
    const auto* ids = List("profileIds");
    const auto* names = List("profileNames");
    if (!ids || !names || ids->size() != names->size() || ids->size() > 100) return 0;
    return static_cast<int>(ids->size());
  }
  std::string ListText(const char* key, int i) const {
    const auto* list = List(key);
    if (!list || i < 0 || static_cast<size_t>(i) >= list->size()) return {};
    const auto* value = std::get_if<std::string>(&(*list)[static_cast<size_t>(i)]);
    return value ? *value : std::string();
  }
  bool Flag(const char* key) const {
    const auto it = data_.find(flutter::EncodableValue(std::string(key)));
    if (it == data_.end()) return false;
    const auto* value = std::get_if<bool>(&it->second);
    return value && *value;
  }
  bool Visible() const { return hwnd_ && IsWindowVisible(hwnd_); }
  void Event(const std::string& event) {
    if (channel_) channel_->InvokeMethod("event",
        std::make_unique<flutter::EncodableValue>(std::string(event)));
  }
  void Close(bool notify = true, const char* action = "closed") {
    if (closing_ || !Visible()) return;
    closing_ = true;
    KillTimer(hwnd_, 1);
    ShowWindow(hwnd_, SW_HIDE);
    hover_ = pressed_ = keyboard_ = -1;
    pending_ = false; view_ = View::Main; page_ = 0;
    closing_ = false;
    if (notify && !opening_) Event(action);
  }
  int X(int n) const { return MulDiv(n, width_, kWidth); }
  int Y(int n) const { return MulDiv(n, height_, kHeight); }
  RECT R(int x, int y, int w, int h) const { return {X(x), Y(y), X(x+w), Y(y+h)}; }
  RECT ActionRect(int i) const {
    if (view_ == View::Main) {
      if (i == 0) return R(14,49,kWidth-28,68);
      if (i == 1) return R(14,189,kWidth-28,45);
      return R(14,242+(i-2)*40,kWidth-28,36);
    }
    if (i == 0) return R(14,9,36,35);
    if (view_ == View::Profiles) {
      if (i == 7) return R(14,320,104,34);
      if (i == 8) return R(kWidth-118,320,104,34);
      return R(14,50+(i-1)*43,kWidth-28,37);
    }
    return R(14,60+(i-1)*52,kWidth-28,44);
  }
  int ActionCount() const { return MoonRoadTraySelection::ActionCount(view_); }
  bool Enabled(int i) const {
    return MoonRoadTraySelection::Enabled(view_, i, pending_, Flag("canEdit"),
        Flag("canToggle"), Flag("canExit"), ProfileCount(), page_);
  }
  int Hit(POINT pt) const {
    for (int i=0; i<ActionCount(); ++i) {
      const RECT r=ActionRect(i);
      if (Enabled(i) && PtInRect(&r,pt)) return i;
    }
    return -1;
  }
  void SetView(View view) {
    view_=view; hover_=pressed_=keyboard_=-1;
    if (hwnd_) InvalidateRect(hwnd_,nullptr,FALSE);
  }
  void Select(const std::string& action) {
    pending_=true; SetView(View::Main); Event(action);
  }
  void Activate(int i) {
    if (i<0 || i>=ActionCount() || !Enabled(i)) return;
    if (view_==View::Main) {
      if (i==0) {
        page_=0;
        for (int n=0;n<ProfileCount();++n) {
          if (ListText("profileIds",n)==RawText("selectedProfileId")) {
            page_=n/MoonRoadTraySelection::kPageSize; break;
          }
        }
        SetView(View::Profiles);
      } else if (i==1) SetView(View::Modes);
      else Close(true,i==2 ? "open" : i==4 ? "exit" : Flag("running") ? "disconnect" : "connect");
      return;
    }
    if (i==0) { SetView(View::Main); return; }
    if (view_==View::Profiles) {
      if (i==7 || i==8) {
        page_+=i==7?-1:1; SetView(View::Profiles); return;
      }
      const auto id=ListText("profileIds",page_*MoonRoadTraySelection::kPageSize+i-1);
      if (!id.empty()) Select("profile:"+id);
    } else {
      const char* modes[]={"full","include","exclude"};
      Select(std::string("mode:")+modes[i-1]);
    }
  }
  bool Show() {
    if (Visible()) return true;
    POINT cursor{};
    if (!GetCursorPos(&cursor)) return false;
    MONITORINFO info{}; info.cbSize = sizeof(info);
    if (!GetMonitorInfoW(MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST), &info)) return false;
    opening_ = true;
    if (!hwnd_) {
      WNDCLASSEXW wc{}; wc.cbSize=sizeof(wc);
      wc.hInstance=GetModuleHandleW(nullptr); wc.lpfnWndProc=WndProc;
      wc.lpszClassName=kClass; wc.hCursor=LoadCursorW(nullptr, IDC_ARROW);
      wc.style=CS_DROPSHADOW;
      if (!RegisterClassExW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) {
        opening_=false; return false;
      }
      hwnd_=CreateWindowExW(WS_EX_TOOLWINDOW|WS_EX_TOPMOST, kClass,
          L"MoonRoad tray panel", WS_POPUP, cursor.x,cursor.y,1,1,
          nullptr,nullptr,wc.hInstance,this);
      if (!hwnd_) { opening_=false; return false; }
    }
    if (!SetWindowPos(hwnd_, HWND_TOPMOST, cursor.x,cursor.y,1,1,SWP_NOACTIVATE)) {
      opening_=false; return false;
    }
    const UINT dpi=GetDpiForWindow(hwnd_);
    const int scale=static_cast<int>(dpi ? dpi : 96);
    const RECT wa=info.rcWork;
    width_=std::min(MulDiv(kWidth,scale,96),static_cast<int>(wa.right-wa.left));
    height_=std::min(MulDiv(kHeight,scale,96),static_cast<int>(wa.bottom-wa.top));
    if (width_<=0 || height_<=0) { opening_=false; return false; }
    const int gap=MulDiv(8,scale,96);
    const int x=std::clamp(static_cast<int>(cursor.x)-width_+gap,static_cast<int>(wa.left),static_cast<int>(wa.right)-width_);
    int y=cursor.y-height_-gap;
    if (y<wa.top) y=cursor.y+gap;
    y=std::clamp(y,static_cast<int>(wa.top),static_cast<int>(wa.bottom)-height_);
    if (!SetWindowPos(hwnd_, HWND_TOPMOST,x,y,width_,height_,SWP_NOACTIVATE)) {
      opening_=false; return false;
    }
    HRGN region=CreateRoundRectRgn(0,0,width_+1,height_+1,X(22),Y(22));
    if (region && !SetWindowRgn(hwnd_,region,FALSE)) DeleteObject(region);
    hover_=pressed_=keyboard_=-1; outside_armed_=false;
    pending_=false; view_=View::Main; page_=0;
    ShowWindow(hwnd_,SW_SHOW); SetForegroundWindow(hwnd_);
    if (GetForegroundWindow()!=hwnd_ || !Visible()) {
      Close(false); opening_=false; return false;
    }
    SetFocus(hwnd_);
    if (!SetTimer(hwnd_,1,100,nullptr)) { Close(false); opening_=false; return false; }
    opening_=false; InvalidateRect(hwnd_,nullptr,FALSE); return true;
  }
  void Fill(HDC dc, RECT r, COLORREF color, int radius=0) const {
    HBRUSH brush=CreateSolidBrush(color);
    if (!brush) return;
    if (!radius) { FillRect(dc,&r,brush); }
    else {
      const auto oldBrush=SelectObject(dc,brush);
      const auto oldPen=SelectObject(dc,GetStockObject(NULL_PEN));
      RoundRect(dc,r.left,r.top,r.right,r.bottom,X(radius),Y(radius));
      SelectObject(dc,oldPen); SelectObject(dc,oldBrush);
    }
    DeleteObject(brush);
  }
  void Label(HDC dc, RECT r, const std::wstring& text, COLORREF color,
             int size=13, int weight=FW_NORMAL, UINT align=DT_LEFT) const {
    HFONT font=CreateFontW(-Y(size),0,0,0,weight,FALSE,FALSE,FALSE,
        DEFAULT_CHARSET,OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,CLEARTYPE_QUALITY,
        DEFAULT_PITCH|FF_DONTCARE,L"Segoe UI");
    HGDIOBJ old=font ? SelectObject(dc,font) : nullptr;
    SetTextColor(dc,color); SetBkMode(dc,TRANSPARENT);
    DrawTextW(dc,text.c_str(),static_cast<int>(text.size()),&r,
        align|DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
    if (old) SelectObject(dc,old);
    if (font) DeleteObject(font);
  }
  void Paint(HDC dc) const {
    const bool light=Flag("light");
    const COLORREF bg=light?RGB(244,246,252):RGB(12,16,27);
    const COLORREF card=light?RGB(255,255,255):RGB(22,29,44);
    const COLORREF fg=light?RGB(32,38,55):RGB(232,237,255);
    const COLORREF muted=light?RGB(81,89,107):RGB(155,168,193);
    const COLORREF accent=light?RGB(73,95,186):RGB(169,184,255);
    const COLORREF green=light?RGB(22,122,96):RGB(121,213,187);
    const COLORREF warning=light?RGB(145,90,10):RGB(250,191,110);
    const COLORREF selected=light?RGB(223,227,255):RGB(48,58,89);
    Fill(dc,R(0,0,kWidth,kHeight),light?RGB(207,212,230):RGB(55,63,82));
    Fill(dc,R(1,1,kWidth-2,kHeight-2),bg,22);
    const auto focus = [&](int i) {
      if (keyboard_==i) { RECT r=ActionRect(i); InflateRect(&r,-X(3),-Y(3)); DrawFocusRect(dc,&r); }
    };
    const auto highlighted = [&](int i) { return Enabled(i)&&(hover_==i||keyboard_==i); };
    if (view_!=View::Main) {
      Fill(dc,ActionRect(0),highlighted(0)?selected:card,10);
      Label(dc,ActionRect(0),L"\u2190",accent,20,FW_SEMIBOLD,DT_CENTER); focus(0);
      Label(dc,R(61,9,kWidth-80,35),Text(view_==View::Profiles?"chooseProfile":"chooseMode"),fg,18,FW_SEMIBOLD);
      if (view_==View::Profiles) {
        const int count=ProfileCount();
        for (int i=1;i<=MoonRoadTraySelection::kPageSize;++i) {
          const int n=page_*MoonRoadTraySelection::kPageSize+i-1;
          if (n>=count) break;
          const bool active=ListText("profileIds",n)==RawText("selectedProfileId");
          Fill(dc,ActionRect(i),highlighted(i)||active?selected:card,10);
          Label(dc,R(26,50+(i-1)*43,kWidth-86,37),Wide(ListText("profileNames",n)),Enabled(i)?fg:muted,14,FW_MEDIUM);
          if (active) Label(dc,R(kWidth-56,50+(i-1)*43,30,37),L"\u2713",accent,16,FW_SEMIBOLD,DT_CENTER);
          focus(i);
        }
        if (count==0) Label(dc,R(26,64,kWidth-52,30),Text("profile"),muted,14);
        if (!Flag("canEdit")) Label(dc,R(20,305,kWidth-40,14),Text("locked"),muted,11);
        const int pages=MoonRoadTraySelection::PageCount(count);
        if (pages>1) {
          for (int i=7;i<=8;++i) {
            Fill(dc,ActionRect(i),highlighted(i)?selected:card,10);
            Label(dc,ActionRect(i),Text(i==7?"previousPage":"nextPage"),Enabled(i)?fg:muted,13,FW_MEDIUM,DT_CENTER); focus(i);
          }
          Label(dc,R((kWidth-72)/2,320,72,34),std::to_wstring(page_+1)+L" / "+std::to_wstring(pages),muted,13,FW_NORMAL,DT_CENTER);
        }
      } else {
        const char* labels[]={"fullMode","includeMode","excludeMode"};
        const char* modes[]={"full","include","exclude"};
        for (int i=1;i<=3;++i) {
          const bool active=RawText("routingMode")==modes[i-1];
          Fill(dc,ActionRect(i),highlighted(i)||active?selected:card,12);
          Label(dc,R(26,60+(i-1)*52,kWidth-86,44),Text(labels[i-1]),Enabled(i)?fg:muted,15,FW_MEDIUM);
          if (active) Label(dc,R(kWidth-56,60+(i-1)*52,30,44),L"\u2713",accent,16,FW_SEMIBOLD,DT_CENTER);
          focus(i);
        }
        if (!Flag("canEdit")) Label(dc,R(20,228,kWidth-40,28),Text("locked"),muted,12);
        else if (!RawText("noRules").empty()) {
          RECT note=R(20,228,kWidth-40,54);
          HFONT font=CreateFontW(-Y(12),0,0,0,FW_NORMAL,FALSE,FALSE,FALSE,DEFAULT_CHARSET,OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,CLEARTYPE_QUALITY,DEFAULT_PITCH|FF_DONTCARE,L"Segoe UI");
          const auto previous=font?SelectObject(dc,font):nullptr;
          SetTextColor(dc,warning); SetBkMode(dc,TRANSPARENT);
          const auto message=Text("noRules");
          DrawTextW(dc,message.c_str(),static_cast<int>(message.size()),&note,DT_WORDBREAK|DT_NOPREFIX);
          if(previous) SelectObject(dc,previous);
          if(font) DeleteObject(font);
        }
      }
      return;
    }
    HICON icon=reinterpret_cast<HICON>(LoadImageW(GetModuleHandleW(nullptr),
        MAKEINTRESOURCEW(IDI_APP_ICON),IMAGE_ICON,X(28),Y(28),LR_SHARED));
    if (icon) DrawIconEx(dc,X(15),Y(12),icon,X(28),Y(28),0,nullptr,DI_NORMAL);
    Label(dc,R(51,8,115,36),L"MoonRoad",fg,21,FW_SEMIBOLD);
    if (!pending_) Label(dc,R(170,9,kWidth-185,35),Text("status"),Flag("healthy")?green:Flag("attention")?warning:muted,13,FW_SEMIBOLD,DT_RIGHT);
    Fill(dc,ActionRect(0),highlighted(0)?selected:card,14);
    Label(dc,R(26,53,kWidth-82,25),Text("profile"),fg,15,FW_SEMIBOLD);
    Label(dc,R(26,79,kWidth-52,18),Text("detail"),muted,12);
    Label(dc,R(26,96,kWidth-52,16),Text("duration"),accent,12);
    if (Enabled(0)) Label(dc,R(kWidth-53,53,25,25),L"\u203A",accent,20,FW_SEMIBOLD,DT_CENTER);
    focus(0);
    Fill(dc,R(14,125,(kWidth-36)/2,56),card,14); Fill(dc,R(kWidth/2+4,125,(kWidth-36)/2,56),card,14);
    Label(dc,R(26,129,(kWidth-84)/2,20),Text("receivedLabel"),muted,12);
    Label(dc,R(26,149,(kWidth-84)/2,27),Text("received"),accent,17,FW_SEMIBOLD);
    Label(dc,R(kWidth/2+16,129,(kWidth-84)/2,20),Text("sentLabel"),muted,12);
    Label(dc,R(kWidth/2+16,149,(kWidth-84)/2,27),Text("sent"),accent,17,FW_SEMIBOLD);
    Fill(dc,ActionRect(1),highlighted(1)?selected:card,12);
    Label(dc,R(26,190,kWidth-82,22),Text("modeLabel"),fg,13,FW_SEMIBOLD);
    Label(dc,R(26,210,kWidth-82,20),Text("mode"),muted,12);
    if (Enabled(1)) Label(dc,R(kWidth-53,195,25,32),L"\u203A",accent,20,FW_SEMIBOLD,DT_CENTER);
    focus(1);
    if (pending_) Label(dc,R(170,9,kWidth-185,35),Text("saving"),accent,13,FW_SEMIBOLD,DT_RIGHT);
    const char* keys[]={"open","toggle","exit"};
    const wchar_t* glyphs[]={L"\u2197",L"\u23FB",L"\u21AA"};
    for (int i=0;i<3;++i) {
      const int action=i+2;
      const bool enabled=Enabled(action);
      Fill(dc,ActionRect(action),enabled&&(hover_==action||keyboard_==action||i==0)?selected:card,12);
      Label(dc,R(26,242+i*40,24,36),glyphs[i],enabled?accent:muted,19,FW_SEMIBOLD);
      Label(dc,R(57,242+i*40,kWidth-84,36),Text(keys[i]),enabled?fg:muted,14,FW_MEDIUM);
      focus(action);
    }
  }
  LRESULT Handle(UINT message, WPARAM wp, LPARAM lp) {
    switch (message) {
      case WM_PAINT: {
        PAINTSTRUCT ps{}; HDC dc=BeginPaint(hwnd_,&ps);
        HDC mem=CreateCompatibleDC(dc);
        HBITMAP bitmap=mem?CreateCompatibleBitmap(dc,width_,height_):nullptr;
        if (mem&&bitmap) { const auto old=SelectObject(mem,bitmap); Paint(mem); BitBlt(dc,0,0,width_,height_,mem,0,0,SRCCOPY); SelectObject(mem,old); }
        else Paint(dc);
        if (bitmap) DeleteObject(bitmap);
        if (mem) DeleteDC(mem);
        EndPaint(hwnd_,&ps); return 0;
      }
      case WM_ERASEBKGND: return 1;
      case WM_ACTIVATE: if (LOWORD(wp)==WA_INACTIVE&&!opening_) Close(); return 0;
      case WM_CANCELMODE: case WM_CLOSE: case WM_DISPLAYCHANGE: Close(); return 0;
      case WM_DPICHANGED: if (!opening_) Close(); return 0;
      case WM_TIMER: {
        if (wp==1&&!opening_&&Visible()) {
          if (GetForegroundWindow()!=hwnd_) Close();
          else {
            const bool down=(GetAsyncKeyState(VK_LBUTTON)&0x8000)||(GetAsyncKeyState(VK_RBUTTON)&0x8000);
            if (!down) outside_armed_=true;
            if (down&&outside_armed_) { POINT p{}; RECT r{}; if (GetCursorPos(&p)&&GetWindowRect(hwnd_,&r)&&!PtInRect(&r,p)) Close(); }
          }
        }
        return 0;
      }
      case WM_MOUSEMOVE: {
        TRACKMOUSEEVENT t{}; t.cbSize=sizeof(t); t.dwFlags=TME_LEAVE; t.hwndTrack=hwnd_; TrackMouseEvent(&t);
        const int hit=Hit({GET_X_LPARAM(lp),GET_Y_LPARAM(lp)});
        if (hover_!=hit||keyboard_!=-1) { hover_=hit; keyboard_=-1; InvalidateRect(hwnd_,nullptr,FALSE); }
        return 0;
      }
      case WM_MOUSELEAVE: hover_=pressed_=-1; InvalidateRect(hwnd_,nullptr,FALSE); return 0;
      case WM_LBUTTONDOWN: pressed_=Hit({GET_X_LPARAM(lp),GET_Y_LPARAM(lp)}); return 0;
      case WM_LBUTTONUP: { const int hit=Hit({GET_X_LPARAM(lp),GET_Y_LPARAM(lp)}); if (hit==pressed_) Activate(hit); pressed_=-1; return 0; }
      case WM_KEYDOWN:
        if (wp==VK_ESCAPE) { Close(); return 0; }
        if (wp==VK_UP||wp==VK_DOWN||wp==VK_TAB) {
          const int step=(wp==VK_UP||(wp==VK_TAB&&(GetKeyState(VK_SHIFT)&0x8000)))?-1:1;
          const int count=ActionCount();
          if (keyboard_<0 || keyboard_>=count) keyboard_=step<0?0:count-1;
          for (int n=0;n<count;++n) {
            keyboard_=(keyboard_+step+count)%count;
            if (Enabled(keyboard_)) break;
          }
          if (!Enabled(keyboard_)) keyboard_=-1;
          InvalidateRect(hwnd_,nullptr,FALSE); return 0;
        }
        if (wp==VK_RETURN||wp==VK_SPACE) { Activate(keyboard_); return 0; }
        break;
      default: break;
    }
    return DefWindowProcW(hwnd_,message,wp,lp);
  }
  static LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wp, LPARAM lp) {
    auto* panel=reinterpret_cast<MoonRoadTrayPanel*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
    if (message==WM_NCCREATE) {
      panel=static_cast<MoonRoadTrayPanel*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
      panel->hwnd_=hwnd;
      SetWindowLongPtrW(hwnd,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(panel));
    }
    if (!panel) return DefWindowProcW(hwnd,message,wp,lp);
    const auto result=panel->Handle(message,wp,lp);
    if (message==WM_NCDESTROY) { SetWindowLongPtrW(hwnd,GWLP_USERDATA,0); panel->hwnd_=nullptr; }
    return result;
  }
};
