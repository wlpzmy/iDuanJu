#include <cstdlib>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <string>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {
void EnsureLoopbackNoProxyVar(const char* name) {
  char* raw = nullptr;
  size_t len = 0;
  std::string current;
  if (_dupenv_s(&raw, &len, name) == 0 && raw != nullptr) {
    current.assign(raw);
    std::free(raw);
  }
  auto contains_token = [&](const std::string& token) -> bool {
    size_t start = 0;
    while (start <= current.size()) {
      size_t comma = current.find(',', start);
      size_t end = (comma == std::string::npos) ? current.size() : comma;
      size_t a = start;
      while (a < end && (current[a] == ' ' || current[a] == '\t')) ++a;
      size_t b = end;
      while (b > a && (current[b - 1] == ' ' || current[b - 1] == '\t')) --b;
      if (b - a == token.size() && current.compare(a, b - a, token) == 0) {
        return true;
      }
      if (comma == std::string::npos) break;
      start = comma + 1;
    }
    return false;
  };
  std::string updated = current;
  for (const char* entry : {"127.0.0.1", "localhost", "::1"}) {
    if (!contains_token(entry)) {
      if (!updated.empty() && updated.back() != ',') {
        updated.push_back(',');
      }
      updated.append(entry);
    }
  }
  if (updated != current) {
    _putenv_s(name, updated.c_str());
  }
}

void EnsureLoopbackNoProxy() {
  EnsureLoopbackNoProxyVar("no_proxy");
  EnsureLoopbackNoProxyVar("NO_PROXY");
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Guarantee libmpv/FFmpeg & reqwest never route our local 127.0.0.1 stream proxy through a system/env HTTP proxy.
  EnsureLoopbackNoProxy();
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"i短剧完整版", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
