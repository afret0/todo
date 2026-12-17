#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

#ifndef EVENT_SYSTEM_MOVESIZEEXIT
#define EVENT_SYSTEM_MOVESIZEEXIT 0x000B
#endif

namespace {

constexpr UINT_PTR kPreviewBoundsTimerId = 0x70D0;
FlutterWindow* g_preview_host = nullptr;

void CALLBACK PreviewWinEventCallback(HWINEVENTHOOK hook, DWORD event,
                                      HWND hwnd, LONG id_object,
                                      LONG id_child, DWORD event_thread,
                                      DWORD event_time) {
  if (!g_preview_host || id_object != OBJID_WINDOW || id_child != CHILDID_SELF) {
    return;
  }
  g_preview_host->OnPreviewWinEvent(hwnd, event);
}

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

  preview_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "todo/preview_window",
          &flutter::StandardMethodCodec::GetInstance());
  preview_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "configure") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args) {
            ConfigurePreviewWindow(*args);
          }
          result->Success();
          return;
        }
        if (call.method_name() == "close") {
          HWND target = preview_hwnd_;
          if (!target || !IsWindow(target)) {
            target = FindPreviewHwnd();
          }
          if (target) {
            ReportPreviewBounds();
            PostMessage(target, WM_CLOSE, 0, 0);
          }
          preview_hwnd_ = nullptr;
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  g_preview_host = this;
  preview_move_hook_ = SetWinEventHook(
      EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_LOCATIONCHANGE, nullptr,
      PreviewWinEventCallback, GetCurrentProcessId(), 0, WINEVENT_OUTOFCONTEXT);
  preview_exit_hook_ = SetWinEventHook(
      EVENT_SYSTEM_MOVESIZEEXIT, EVENT_SYSTEM_MOVESIZEEXIT, nullptr,
      PreviewWinEventCallback, GetCurrentProcessId(), 0, WINEVENT_OUTOFCONTEXT);

  return true;
}

void FlutterWindow::OnDestroy() {
  if (preview_move_hook_) {
    UnhookWinEvent(preview_move_hook_);
    preview_move_hook_ = nullptr;
  }
  if (preview_exit_hook_) {
    UnhookWinEvent(preview_exit_hook_);
    preview_exit_hook_ = nullptr;
  }
  KillTimer(GetHandle(), kPreviewBoundsTimerId);
  g_preview_host = nullptr;
  preview_channel_ = nullptr;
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

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_TIMER:
      if (wparam == kPreviewBoundsTimerId) {
        KillTimer(hwnd, kPreviewBoundsTimerId);
        ReportPreviewBounds();
        return 0;
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

namespace {

struct PreviewEnumContext {
  DWORD process_id;
  HWND result;
};

BOOL CALLBACK CollectPreviewWindow(HWND hwnd, LPARAM lparam) {
  auto* context = reinterpret_cast<PreviewEnumContext*>(lparam);
  DWORD pid = 0;
  GetWindowThreadProcessId(hwnd, &pid);
  if (pid != context->process_id) {
    return TRUE;
  }
  wchar_t class_name[64];
  if (GetClassNameW(hwnd, class_name, 64) &&
      wcscmp(class_name, L"FLUTTER_MULTI_WINDOW_WIN32_WINDOW") == 0) {
    context->result = hwnd;
    return FALSE;
  }
  return TRUE;
}

int PreviewIntArg(const flutter::EncodableMap& args, const char* key,
                  int fallback) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) {
    return fallback;
  }
  if (const auto* v = std::get_if<int32_t>(&it->second)) {
    return *v;
  }
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
    return static_cast<int>(*v64);
  }
  return fallback;
}

}  // namespace

HWND FlutterWindow::FindPreviewHwnd() {
  if (preview_hwnd_ && IsWindow(preview_hwnd_)) {
    return preview_hwnd_;
  }
  PreviewEnumContext context{GetCurrentProcessId(), nullptr};
  EnumWindows(CollectPreviewWindow, reinterpret_cast<LPARAM>(&context));
  preview_hwnd_ = context.result;
  return preview_hwnd_;
}

void FlutterWindow::ConfigurePreviewWindow(const flutter::EncodableMap& args) {
  HWND hwnd = FindPreviewHwnd();
  if (!hwnd) {
    return;
  }
  auto title_it = args.find(flutter::EncodableValue("title"));
  if (title_it != args.end()) {
    if (const auto* title = std::get_if<std::string>(&title_it->second)) {
      int len = MultiByteToWideChar(CP_UTF8, 0, title->c_str(), -1, nullptr, 0);
      if (len > 0) {
        std::wstring wide(len, L'\0');
        MultiByteToWideChar(CP_UTF8, 0, title->c_str(), -1, wide.data(), len);
        SetWindowTextW(hwnd, wide.c_str());
      }
    }
  }
  int width = PreviewIntArg(args, "width", 640);
  int height = PreviewIntArg(args, "height", 480);
  auto x_it = args.find(flutter::EncodableValue("x"));
  auto y_it = args.find(flutter::EncodableValue("y"));
  if (x_it != args.end() && y_it != args.end()) {
    int x = PreviewIntArg(args, "x", 0);
    int y = PreviewIntArg(args, "y", 0);
    RECT restored{x, y, x + width, y + height};
    if (MonitorFromRect(&restored, MONITOR_DEFAULTTONULL) != nullptr) {
      SetWindowPos(hwnd, nullptr, x, y, width, height,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      return;
    }
  }
  RECT work{0, 0, 1280, 800};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  int x = work.left + ((work.right - work.left) - width) / 2;
  int y = work.top + ((work.bottom - work.top) - height) / 2;
  SetWindowPos(hwnd, nullptr, x, y, width, height,
               SWP_NOZORDER | SWP_NOACTIVATE);
}

void FlutterWindow::OnPreviewWinEvent(HWND hwnd, DWORD event) {
  if (!preview_hwnd_ || hwnd != preview_hwnd_) {
    return;
  }
  if (event == EVENT_SYSTEM_MOVESIZEEXIT) {
    KillTimer(GetHandle(), kPreviewBoundsTimerId);
    ReportPreviewBounds();
    return;
  }
  SchedulePreviewBoundsReport();
}

void FlutterWindow::SchedulePreviewBoundsReport() {
  SetTimer(GetHandle(), kPreviewBoundsTimerId, 500, nullptr);
}

void FlutterWindow::ReportPreviewBounds() {
  HWND hwnd = preview_hwnd_;
  if (!hwnd || !IsWindow(hwnd) || !IsWindowVisible(hwnd)) {
    return;
  }
  RECT rect{};
  if (!GetWindowRect(hwnd, &rect)) {
    return;
  }
  flutter::EncodableMap bounds{
      {flutter::EncodableValue("x"), flutter::EncodableValue(rect.left)},
      {flutter::EncodableValue("y"), flutter::EncodableValue(rect.top)},
      {flutter::EncodableValue("width"),
       flutter::EncodableValue(rect.right - rect.left)},
      {flutter::EncodableValue("height"),
       flutter::EncodableValue(rect.bottom - rect.top)},
  };
  if (preview_channel_) {
    preview_channel_->InvokeMethod(
        "bounds", std::make_unique<flutter::EncodableValue>(bounds));
  }
}
