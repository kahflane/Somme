#include "my_application.h"

#include <dlfcn.h>
#include <limits.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

#include <string>

// Asks the Rust side whether the program was started for a job with no
// window, like `--mcp` for an agent. It does the job and gives the exit
// code, or -1 when the app should open as usual.
static int RunMode(const char* arg) {
  char path[PATH_MAX];
  const ssize_t length = readlink("/proc/self/exe", path, sizeof(path) - 1);
  if (length <= 0) {
    return -1;
  }
  const std::string program(path, static_cast<size_t>(length));
  const size_t slash = program.rfind('/');
  if (slash == std::string::npos) {
    return -1;
  }
  // The library sits beside the program, as Flutter lays the app out.
  const std::string library =
      program.substr(0, slash) + "/lib/librust_lib_somme.so";
  void* handle = dlopen(library.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (handle == nullptr) {
    return -1;
  }
  typedef int (*RunModeFn)(const char*);
  RunModeFn run = reinterpret_cast<RunModeFn>(dlsym(handle, "somme_run_mode"));
  return run == nullptr ? -1 : run(arg);
}

int main(int argc, char** argv) {
  // A program that goes away while Somme writes to it (a language server,
  // git, an agent's connection) must give Somme an error, not end it. Rust
  // programs do this on their own; this one starts in C++. Programs Somme
  // starts get the usual signal back.
  signal(SIGPIPE, SIG_IGN);
  // A path to open is no job: only options are asked about.
  if (argc > 1 && strncmp(argv[1], "--", 2) == 0) {
    const int code = RunMode(argv[1]);
    if (code >= 0) {
      return code;
    }
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
