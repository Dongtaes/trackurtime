#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#include "my_application.h"

// Command forwarding lives here, before the Flutter engine is created, and not
// in Dart. A desktop keybinding runs `trackurtime toggle` on every press --
// that is the only global-hotkey path that works under Wayland, because
// keybinder cannot see Wayland keystrokes -- and booting the engine to write
// one line to a socket costs ~1.1s per press. Doing it in plain POSIX before
// gtk_init makes it imperceptible.
//
// The socket path must stay in step with SingleInstance.defaultSocketPath in
// lib/platform/instance/single_instance.dart.

namespace {

void GetSocketPath(char* out, size_t out_size) {
  const char* runtime_dir = getenv("XDG_RUNTIME_DIR");
  if (runtime_dir == nullptr || runtime_dir[0] == '\0') {
    // Matches Dart's Directory.systemTemp, which honours TMPDIR.
    runtime_dir = getenv("TMPDIR");
    if (runtime_dir == nullptr || runtime_dir[0] == '\0') {
      runtime_dir = "/tmp";
    }
  }
  snprintf(out, out_size, "%s/trackurtime.sock", runtime_dir);
}

// Commands that only report state. If no instance is running, these say so and
// exit rather than starting the app: `trackurtime status` is a question, and
// answering a question by launching a GUI is surprising -- and in a polling
// loop it spawns an instance per call.
//
// Everything else falls through to a normal launch when nothing is listening,
// because pressing the hotkey while the app is closed should start it.
bool IsQuery(const char* command) {
  static const char* kQueries[] = {"ping", "status", "autostart"};
  for (const char* query : kQueries) {
    if (strcmp(command, query) == 0) {
      return true;
    }
  }
  return false;
}

// Returns true when a running instance answered, meaning this process is done
// and must not start a second copy of the app.
bool ForwardCommand(const char* command) {
  char socket_path[256];
  GetSocketPath(socket_path, sizeof(socket_path));

  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) {
    return false;
  }

  struct sockaddr_un address;
  memset(&address, 0, sizeof(address));
  address.sun_family = AF_UNIX;
  strncpy(address.sun_path, socket_path, sizeof(address.sun_path) - 1);

  if (connect(fd, reinterpret_cast<struct sockaddr*>(&address),
              sizeof(address)) != 0) {
    close(fd);
    return false;
  }

  char request[512];
  int request_length =
      snprintf(request, sizeof(request), "%s\n", command);
  if (request_length < 0 || write(fd, request, request_length) < 0) {
    close(fd);
    return false;
  }

  // The reply is one short line. A partial read only truncates what we echo,
  // so it is not worth looping over.
  char reply[512];
  ssize_t reply_length = read(fd, reply, sizeof(reply) - 1);
  close(fd);
  if (reply_length <= 0) {
    return false;
  }
  reply[reply_length] = '\0';
  fputs(reply, stdout);
  return true;
}

}  // namespace

int main(int argc, char** argv) {
  // Only a bare `trackurtime <command> [args...]` is a forwarded command.
  // Anything starting with '-' is a Flutter or GTK flag and belongs to the
  // app. Arguments are rejoined with spaces, so `trackurtime track Chapter 3`
  // arrives as one line -- the protocol is line-oriented.
  if (argc >= 2 && argv[1][0] != '-') {
    char command[512];
    size_t used = 0;
    for (int i = 1; i < argc && used + 1 < sizeof(command); i++) {
      int written = snprintf(command + used, sizeof(command) - used, "%s%s",
                             i > 1 ? " " : "", argv[i]);
      if (written < 0) {
        break;
      }
      used += static_cast<size_t>(written);
    }
    command[sizeof(command) - 1] = '\0';

    if (ForwardCommand(command)) {
      return 0;
    }

    if (IsQuery(command)) {
      fputs("not running\n", stdout);
      return 1;
    }
  }

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
