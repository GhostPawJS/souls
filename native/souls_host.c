/* Clock, time zone and file system primitives. */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/random.h>
#endif

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>

double souls_now(value unit) {
  struct timeval now;
  (void)unit;
  gettimeofday(&now, NULL);
  return (double)now.tv_sec * 1000 + now.tv_usec / 1000;
}

static int local(double seconds, struct tm *out) {
  time_t at = (time_t)seconds;
  static int ready = 0;
  if (!ready) {
    tzset();
    ready = 1;
  }
  return localtime_r(&at, out) != NULL;
}

double souls_zone_offset(double seconds) {
  struct tm at;
  return local(seconds, &at) ? (double)at.tm_gmtoff : 0;
}

value souls_isatty(value fd) { return Val_bool(isatty(Int_val(fd))); }

/* 0 missing, 1 regular file, 2 directory, 3 anything else */
value souls_file_kind(value path) {
  struct stat info;
  if (stat(String_val(path), &info) != 0) return Val_int(0);
  return Val_int(S_ISREG(info.st_mode) ? 1 : S_ISDIR(info.st_mode) ? 2 : 3);
}

value souls_fingerprint(value path) {
  struct stat info;
  char text[96];
  if (stat(String_val(path), &info) != 0) return caml_alloc_string(0);
#ifdef __APPLE__
  struct timespec changed = info.st_ctimespec;
#else
  struct timespec changed = info.st_ctim;
#endif
  snprintf(text, sizeof text, "%llu:%lld.%09ld", (unsigned long long)info.st_ino,
           (long long)changed.tv_sec, (long)changed.tv_nsec);
  return caml_copy_string(text);
}

static const char *error_name(int code) {
  switch (code) {
  case ENOENT: return "ENOENT";
  case ENOTDIR: return "ENOTDIR";
  case EEXIST: return "EEXIST";
  case EACCES: return "EACCES";
  case EPERM: return "EPERM";
  case EROFS: return "EROFS";
  case EISDIR: return "EISDIR";
  case ENOSPC: return "ENOSPC";
  case ENAMETOOLONG: return "ENAMETOOLONG";
  case ELOOP: return "ELOOP";
  case EMFILE: return "EMFILE";
  default: return "EIO";
  }
}

/* Reads like the message Node.js reports for the same failure. */
static const char *error_text(int code) {
  switch (code) {
  case ENOENT: return "no such file or directory";
  case ENOTDIR: return "not a directory";
  case EACCES: return "permission denied";
  case EPERM: return "operation not permitted";
  case EROFS: return "read-only file system";
  case EISDIR: return "illegal operation on a directory";
  case ENOSPC: return "no space left on device";
  case ENAMETOOLONG: return "name too long";
  case ELOOP: return "too many symbolic links encountered";
  case EMFILE: return "too many open files";
  default: return "i/o error";
  }
}

CAMLnoret static void fail(const char *call, const char *path) {
  char message[PATH_MAX + 128];
  int code = errno;
  snprintf(message, sizeof message, "%s: %s, %s '%s'", error_name(code), error_text(code), call, path);
  caml_raise_with_string(*caml_named_value("souls.other"), message);
}

value souls_pause(value unit) {
  struct timespec millisecond = {0, 1000000};
  caml_enter_blocking_section();
  nanosleep(&millisecond, NULL);
  caml_leave_blocking_section();
  return unit;
}

/* Streams. Whoever started this program may have made them non-blocking, so both sides wait. */

static int wait_for(int fd, short events) {
  struct pollfd ready = {fd, events, 0};
  if (errno == EINTR) return 1;
  if (errno != EAGAIN && errno != EWOULDBLOCK) return 0;
  poll(&ready, 1, -1);
  return 1;
}

value souls_write(value fd, value text) {
  CAMLparam1(text);
  char part[65536];
  mlsize_t size = caml_string_length(text), done = 0;
  while (done < size) {
    size_t length = size - done < sizeof part ? size - done : sizeof part;
    ssize_t written;
    memcpy(part, String_val(text) + done, length);
    caml_enter_blocking_section();
    do written = write(Int_val(fd), part, length);
    while (written < 0 && wait_for(Int_val(fd), POLLOUT));
    caml_leave_blocking_section();
    if (written < 0) CAMLreturn(caml_copy_string(strerror(errno)));
    done += (mlsize_t)written;
  }
  CAMLreturn(caml_alloc_string(0));
}

value souls_read(value fd, value buffer) {
  CAMLparam1(buffer);
  char part[65536];
  size_t size = caml_string_length(buffer) < sizeof part ? caml_string_length(buffer) : sizeof part;
  ssize_t length;
  caml_enter_blocking_section();
  do length = read(Int_val(fd), part, size);
  while (length < 0 && wait_for(Int_val(fd), POLLIN));
  caml_leave_blocking_section();
  /* A closed input is an empty one. */
  if (length < 0 && errno != EBADF) fail("read", "stdin");
  if (length > 0) memcpy(Bytes_val(buffer), part, (size_t)length);
  CAMLreturn(Val_long(length > 0 ? length : 0));
}

value souls_mkdir(value path) {
  return caml_copy_string(mkdir(String_val(path), 0700) == 0 ? "" : error_name(errno));
}

value souls_create_private(value path) {
  int fd = open(String_val(path), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
  if (fd >= 0)
    close(fd);
  else if (errno != EEXIST)
    fail("open", String_val(path));
  return Val_unit;
}

/* The permissions of a file, or -1 if there is none. */
value souls_file_mode(value path) {
  struct stat info;
  return Val_int(stat(String_val(path), &info) == 0 ? (int)(info.st_mode & 07777) : -1);
}

/* Writes a file that must not exist yet. */
value souls_create_file(value path, value text, value mode) {
  const char *data = String_val(text);
  mlsize_t size = caml_string_length(text), done = 0;
  int fd = open(String_val(path), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, Int_val(mode));
  if (fd < 0) fail("open", String_val(path));
  while (done < size) {
    ssize_t written = write(fd, data + done, size - done);
    if (written < 0 && errno == EINTR) continue;
    if (written < 0) {
      int code = errno;
      close(fd);
      errno = code;
      fail("write", String_val(path));
    }
    done += (mlsize_t)written;
  }
  if (close(fd) != 0) fail("close", String_val(path));
  return Val_unit;
}

value souls_rename(value from, value to) {
  if (rename(String_val(from), String_val(to)) != 0) fail("rename", String_val(from));
  return Val_unit;
}

/* Bytes nobody can foresee. */
value souls_random(value count) {
  value bytes = caml_alloc_string(Long_val(count));
  if (getentropy(Bytes_val(bytes), Long_val(count)) != 0) fail("getentropy", "/dev/urandom");
  return bytes;
}

value souls_realpath(value path) {
  char resolved[PATH_MAX];
  if (realpath(String_val(path), resolved) == NULL) fail("realpath", String_val(path));
  return caml_copy_string(resolved);
}

value souls_user_home(value unit) {
  struct passwd *user = getpwuid(getuid());
  (void)unit;
  return caml_copy_string(user && user->pw_dir ? user->pw_dir : "/");
}
