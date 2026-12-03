#pragma comment(lib, "winhttp.lib")
#include "flutter_window.h"
#include <optional>
#include <winhttp.h>
#include <Windows.h>
#include <winbase.h>
#include <flutter/method_channel.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/standard_method_codec.h>
#include "flutter/generated_plugin_registrant.h"
#include <thread>
#include <limits>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <iostream>
#include <string>
#include <vector>
#include <cwchar>

#define _CRT_SECURE_NO_WARNINGS

std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> mouseEvents;

std::atomic<bool> mainThreadAlive(true);
std::atomic<std::chrono::steady_clock::time_point> lastHeartbeat(std::chrono::steady_clock::now());
std::thread monitorThread;

std::string wideToUtf8(const wchar_t* value) {
    if (value == nullptr) return {};
    const size_t wideLength = wcslen(value);
    if (wideLength > static_cast<size_t>(std::numeric_limits<int>::max())) {
        return {};
    }
    const int wideLengthInt = static_cast<int>(wideLength);
    const int outputLength = WideCharToMultiByte(
        CP_UTF8, WC_ERR_INVALID_CHARS, value, wideLengthInt, nullptr, 0, nullptr, nullptr);
    if (outputLength <= 0) {
        return {};
    }
    std::string converted(static_cast<size_t>(outputLength), '\0');
    const int convertedLength = WideCharToMultiByte(
        CP_UTF8, WC_ERR_INVALID_CHARS, value, wideLengthInt, converted.data(), outputLength, nullptr, nullptr);
    if (convertedLength != outputLength) {
        return {};
    }
    return converted;
}

std::string getProxy() {
    _WINHTTP_CURRENT_USER_IE_PROXY_CONFIG net{};
    if (!WinHttpGetIEProxyConfigForCurrentUser(&net)) {
        return "No Proxy";
    }

    std::wstring proxy;
    // Avoid synchronous PAC evaluation here because this channel runs on the UI thread.
    if (net.lpszProxy != nullptr && net.lpszProxy[0] != L'\0') {
        proxy = net.lpszProxy;
    }

    if (net.lpszProxy != nullptr) GlobalFree(net.lpszProxy);
    if (net.lpszAutoConfigUrl != nullptr) GlobalFree(net.lpszAutoConfigUrl);
    if (net.lpszProxyBypass != nullptr) GlobalFree(net.lpszProxyBypass);
    const auto converted = wideToUtf8(proxy.c_str());
    return converted.empty() ? "No Proxy" : converted;
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

void monitorUIThread() {
    const auto timeout = std::chrono::seconds(5);

    while (mainThreadAlive.load()) {
        auto now = std::chrono::steady_clock::now();
        auto duration = now - lastHeartbeat.load();

        if (duration > timeout) {
            std::cerr << "The UI thread is dead. Terminate the application.";
            std::exit(0);
        }

        std::this_thread::sleep_for(std::chrono::seconds(1));
    }
}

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

  const flutter::MethodChannel<> channel(
      flutter_controller_->engine()->messenger(), "venera/method_channel",
      &flutter::StandardMethodCodec::GetInstance()
  );
  channel.SetMethodCallHandler(
    [](const flutter::MethodCall<>& call,const std::unique_ptr<flutter::MethodResult<>>& result) {
      if(call.method_name() == "getProxy"){
        result->Success(getProxy());
        return;
      }
#ifdef NDEBUG
      else if (call.method_name() == "heartBeat") {

          if (!monitorThread.joinable()) {
              mainThreadAlive = true;
              monitorThread = std::thread{ monitorUIThread };
          }
          lastHeartbeat = std::chrono::steady_clock::now();
          result->Success();
          return;
      }
#endif
      result->NotImplemented();
  });

  flutter::EventChannel<> channel2(
    flutter_controller_->engine()->messenger(), "venera/mouse",
    &flutter::StandardMethodCodec::GetInstance()
  );

  auto eventHandler = std::make_unique<
    flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
    [](
      const flutter::EncodableValue* arguments,
      std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& events){
        mouseEvents = std::move(events);
        return nullptr;
    },
    [](const flutter::EncodableValue* arguments)
      -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        mouseEvents = nullptr;
        return nullptr;
    }
  );

  channel2.SetStreamHandler(std::move(eventHandler));

  const flutter::MethodChannel<> channel3(
    flutter_controller_->engine()->messenger(), "venera/clipboard",
    &flutter::StandardMethodCodec::GetInstance()
  );
  channel3.SetMethodCallHandler(
    [](const flutter::MethodCall<>& call,const std::unique_ptr<flutter::MethodResult<>>& result) {
      if(call.method_name() == "writeImageToClipboard"){
          if (call.arguments() == nullptr ||
              !std::holds_alternative<flutter::EncodableMap>(*call.arguments())) {
              result->Error("INVALID_ARGUMENTS", "Expected an image map", nullptr);
              return;
          }
          const auto& arguments = std::get<flutter::EncodableMap>(*call.arguments());
          auto width_value = arguments.find(flutter::EncodableValue("width"));
          auto height_value = arguments.find(flutter::EncodableValue("height"));
          auto data_value = arguments.find(flutter::EncodableValue("data"));
          if (width_value == arguments.end() || height_value == arguments.end() ||
              data_value == arguments.end() ||
              !std::holds_alternative<std::int32_t>(width_value->second) ||
              !std::holds_alternative<std::int32_t>(height_value->second) ||
              !std::holds_alternative<std::vector<uint8_t>>(data_value->second)) {
              result->Error("INVALID_ARGUMENTS", "Image width, height, or data is invalid", nullptr);
              return;
          }
          const auto& input_data = std::get<std::vector<uint8_t>>(data_value->second);
          std::int32_t width = std::get<std::int32_t>(width_value->second);
          std::int32_t height = std::get<std::int32_t>(height_value->second);
          if (width <= 0 || height <= 0 ||
              static_cast<size_t>(width) > std::numeric_limits<size_t>::max() /
                  static_cast<size_t>(height) / 4) {
              result->Error("INVALID_IMAGE", "Image dimensions are invalid or too large", nullptr);
              return;
          }
          const auto expected_size = static_cast<size_t>(width) *
              static_cast<size_t>(height) * 4;
          if (expected_size != input_data.size()) {
              result->Error("INVALID_IMAGE", "Image dimensions do not match its pixel data", nullptr);
              return;
          }

          std::vector<uint8_t> data(input_data);
          // convert rgba to bgra
          for (size_t i = 0; i < data.size()/4; i++) {
              uint8_t temp = data[i * 4];
              data[i * 4] = data[i * 4 + 2];
              data[i * 4 + 2] = temp;
          }
          
          HBITMAP bitmap = CreateBitmap(
              static_cast<int>(width),
              static_cast<int>(height),
              1,
              32,
              data.data());

          if (!bitmap) {
              result->Error("INVALID_IMAGE", "Could not create clipboard bitmap", nullptr);
              return;
          }

          if (OpenClipboard(NULL))
          {
              if (!EmptyClipboard()) {
                  CloseClipboard();
                  DeleteObject(bitmap);
                  result->Error("CLIPBOARD_ERROR", "Could not clear clipboard", nullptr);
                  return;
              }
              if (SetClipboardData(CF_BITMAP, bitmap) == nullptr) {
                  CloseClipboard();
                  DeleteObject(bitmap);
                  result->Error("CLIPBOARD_ERROR", "Could not set clipboard image", nullptr);
                  return;
              }
              CloseClipboard();
              result->Success();
          }
          else {
              DeleteObject(bitmap);
              result->Error("CLIPBOARD_ERROR", "Could not open clipboard", nullptr);
          }
      }
      else {
          result->NotImplemented();
      }
  });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    // this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
  if (monitorThread.joinable()) {
      mainThreadAlive = false;
      monitorThread.join();
  }
}

void mouse_side_button_listener(unsigned int input)
{
    if(mouseEvents != nullptr)
    {
        mouseEvents->Success(static_cast<int>(input));
    }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
    UINT button = GET_XBUTTON_WPARAM(wparam);
    if (button == XBUTTON1 && message == WM_XBUTTONDOWN)
    {
        mouse_side_button_listener(0);
    }
    else if (button == XBUTTON2 && message == WM_XBUTTONDOWN)
    {
        mouse_side_button_listener(1);
    }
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
          if (flutter_controller_ && flutter_controller_->engine()) {
              flutter_controller_->engine()->ReloadSystemFonts();
          }
          break;
    }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
