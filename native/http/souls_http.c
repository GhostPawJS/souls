/* One HTTP request, through libcurl. It ends when nothing arrives for a while, as in Node.js. */
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#include <curl/curl.h>

#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>

/* Far more than any collection of prompts; it only guards the memory. */
enum { MOST = 1 << 30 };

typedef struct {
  char *data, *etag;
  size_t size, room;
  double heard; /* when something arrived last */
  int is_complete; /* whether the empty line after the headers came; libcurl is content without it */
} answer;

static double now(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return (double)time.tv_sec * 1e3 + (double)time.tv_nsec / 1e6;
}

static size_t read_body(char *part, size_t one, size_t length, void *state) {
  answer *into = state;
  (void)one;
  into->heard = now();
  if (into->size + length > MOST) return 0;
  if (into->size + length > into->room) {
    size_t room = 2 * (into->size + length);
    char *wider = realloc(into->data, room);
    if (wider == NULL) return 0;
    into->data = wider;
    into->room = room;
  }
  memcpy(into->data + into->size, part, length);
  into->size += length;
  return length;
}

static size_t read_header(char *line, size_t one, size_t length, void *state) {
  answer *into = state;
  (void)one;
  into->heard = now();
  /* Every answer starts anew, as after 103; what follows the body changes nothing. */
  if (length > 5 && memcmp(line, "HTTP/", 5) == 0) {
    into->is_complete = 0;
    free(into->etag);
    into->etag = NULL;
  }
  if (into->is_complete) return length;
  into->is_complete = length > 0 && (line[0] == '\r' || line[0] == '\n');
  if (into->etag == NULL && length > 5 && strncasecmp(line, "etag:", 5) == 0) {
    const char *start = line + 5, *end = line + length;
    while (start < end && (*start == ' ' || *start == '\t')) start++;
    while (end > start && (end[-1] == '\r' || end[-1] == '\n' || end[-1] == ' ' || end[-1] == '\t')) end--;
    into->etag = strndup(start, (size_t)(end - start));
  }
  return length;
}

/* Where Linux distributions keep the certificates that a static build cannot know about. */
static const char *certificates(void) {
  static const char *const places[] = {"/etc/ssl/certs/ca-certificates.crt",
                                       "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem",
                                       "/etc/ssl/cert.pem", NULL};
  const char *given = getenv("SSL_CERT_FILE");
  if (given != NULL && *given) return given;
#ifndef __APPLE__
  for (int i = 0; places[i] != NULL; i++) {
    FILE *file = fopen(places[i], "r");
    if (file != NULL) {
      fclose(file);
      return places[i];
    }
  }
#else
  (void)places;
#endif
  return NULL;
}

/* Whether the server went silent. */
static int perform(CURLM *multi, answer *into, double timeout, CURLcode *outcome) {
  int running = 1, left;
  into->heard = now();
  for (;;) {
    if (curl_multi_perform(multi, &running) != CURLM_OK) {
      *outcome = CURLE_OUT_OF_MEMORY;
      return 0;
    }
    if (!running) break;
    double rest = into->heard + timeout - now();
    /* Zero means no limit, as in Node.js. */
    if (timeout > 0 && rest <= 0) return 1;
    curl_multi_poll(multi, NULL, 0, timeout > 0 && rest < 1000 ? (int)rest + 1 : 1000, NULL);
  }
  CURLMsg *message = curl_multi_info_read(multi, &left);
  *outcome = message == NULL ? CURLE_RECV_ERROR : message->data.result;
  return 0;
}

static value text_option(const char *text) {
  return text == NULL ? Val_none : caml_alloc_some(caml_copy_string(text));
}

static value wrapped(int tag, value inner) {
  CAMLparam1(inner);
  value outer = caml_alloc_small(1, tag);
  Field(outer, 0) = inner;
  CAMLreturn(outer);
}

static void prepare(void) { curl_global_init(CURL_GLOBAL_DEFAULT); }

value souls_http_get(value url, value headers, value timeout) {
  CAMLparam3(url, headers, timeout);
  CAMLlocal2(result, part);
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  struct curl_slist *list = NULL;
  answer into = {NULL, NULL, 0, 0, 0, 0};
  char problem[CURL_ERROR_SIZE] = "";
  char *location = NULL;
  const char *authorities = certificates();
  double patience = Double_val(timeout);
  CURLcode outcome = CURLE_OK;
  long status = 0;
  pthread_once(&once, prepare);
  CURL *curl = curl_easy_init();
  CURLM *multi = curl_multi_init();
  if (curl == NULL || multi == NULL) caml_raise_out_of_memory();
  for (mlsize_t i = 0; i < Wosize_val(headers); i++) list = curl_slist_append(list, String_val(Field(headers, i)));
  /* libcurl copies the address. */
  curl_easy_setopt(curl, CURLOPT_URL, String_val(url));
  curl_easy_setopt(curl, CURLOPT_HTTPHEADER, list);
  curl_easy_setopt(curl, CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_1_1);
  curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "http,https");
  /* Node.js knows no proxies either. */
  curl_easy_setopt(curl, CURLOPT_PROXY, "");
  curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(curl, CURLOPT_ERRORBUFFER, problem);
  if (authorities != NULL) curl_easy_setopt(curl, CURLOPT_CAINFO, authorities);
  curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, read_body);
  curl_easy_setopt(curl, CURLOPT_WRITEDATA, &into);
  curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, read_header);
  curl_easy_setopt(curl, CURLOPT_HEADERDATA, &into);
  curl_multi_add_handle(multi, curl);
  caml_enter_blocking_section_no_pending();
  int is_silent = perform(multi, &into, patience, &outcome);
  caml_leave_blocking_section();
  if (is_silent)
    result = wrapped(0, Val_none);
  else if (outcome != CURLE_OK)
    result = wrapped(1, caml_copy_string(*problem ? problem : curl_easy_strerror(outcome)));
  else if (!into.is_complete)
    result = wrapped(1, caml_copy_string("socket hang up"));
  else {
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status);
    curl_easy_getinfo(curl, CURLINFO_REDIRECT_URL, &location);
    result = caml_alloc_tuple(4);
    Store_field(result, 0, Val_long(status));
    part = text_option(into.etag);
    Store_field(result, 1, part);
    part = text_option(location);
    Store_field(result, 2, part);
    part = caml_alloc_initialized_string(into.size, into.size ? into.data : "");
    Store_field(result, 3, part);
    result = wrapped(0, caml_alloc_some(result));
  }
  curl_multi_remove_handle(multi, curl);
  curl_multi_cleanup(multi);
  curl_easy_cleanup(curl);
  curl_slist_free_all(list);
  free(into.data);
  free(into.etag);
  CAMLreturn(result);
}
