#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

// A program with a window has no output of its own. When it was started
// from a console, what a job prints goes there. Output sent to a file or to
// another program, as an agent does with `--mcp`, is left as it is.
static void UseParentConsole() {
  const struct {
    DWORD which;
    const wchar_t* name;
  } streams[] = {{STD_OUTPUT_HANDLE, L"CONOUT$"},
                 {STD_ERROR_HANDLE, L"CONOUT$"},
                 {STD_INPUT_HANDLE, L"CONIN$"}};
  for (const auto& stream : streams) {
    HANDLE now = ::GetStdHandle(stream.which);
    if (now != nullptr && now != INVALID_HANDLE_VALUE) {
      continue;
    }
    HANDLE console = ::CreateFileW(stream.name, GENERIC_READ | GENERIC_WRITE,
                                   FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                   OPEN_EXISTING, 0, nullptr);
    if (console != INVALID_HANDLE_VALUE) {
      ::SetStdHandle(stream.which, console);
    }
  }
}

// Asks the Rust side whether the program was started for a job with no
// window, like `--mcp` for an agent. It does the job and gives the exit
// code, or -1 when the app should open as usual.
static int RunMode(const std::string& arg) {
  // The library sits beside the program, where Windows looks first.
  HMODULE library = ::LoadLibraryW(L"rust_lib_somme.dll");
  if (library == nullptr) {
    return -1;
  }
  typedef int (*RunModeFn)(const char*);
  RunModeFn run = reinterpret_cast<RunModeFn>(
      ::GetProcAddress(library, "somme_run_mode"));
  return run == nullptr ? -1 : run(arg.c_str());
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // A path to open is no job: only options are asked about.
  {
    const std::vector<std::string> asked = GetCommandLineArguments();
    if (!asked.empty() && asked[0].rfind("--", 0) == 0) {
      UseParentConsole();
      const int code = RunMode(asked[0]);
      if (code >= 0) {
        return code;
      }
    }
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
  if (!window.Create(L"Somme", origin, size)) {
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
