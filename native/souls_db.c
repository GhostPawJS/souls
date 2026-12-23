/* SQLite bindings. Handles are passed to OCaml as odd immediates. */
/* SQLite needs it on glibc (mremap), before the first header. */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <string.h>

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>

/* All of SQLite is private to this file, so that a program may link another one as well. */
#define SQLITE_API static
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wall"
#include "sqlite3.c"
#pragma GCC diagnostic pop

#define DB(v) ((sqlite3 *)((v) & ~(value)1))
#define STMT(v) ((sqlite3_stmt *)((v) & ~(value)1))
#define HANDLE(p) ((value)(p) | 1)

/* Closes the connection as well if it never opened properly. */
CAMLnoret static void fail_with(sqlite3 *db, int close) {
  CAMLparam0();
  CAMLlocalN(fault, 2);
  fault[0] = Val_int(db ? sqlite3_extended_errcode(db) : SQLITE_NOMEM);
  fault[1] = caml_copy_string(db ? sqlite3_errmsg(db) : "out of memory");
  if (close) sqlite3_close_v2(db);
  caml_raise_with_args(*caml_named_value("souls.storage"), 2, fault);
  CAMLnoreturn;
}

CAMLnoret static void fail(sqlite3 *db) { fail_with(db, 0); }

/* Connections */

value souls_db_open(value path) {
  sqlite3 *db = NULL;
  int flags = SQLITE_OPEN_URI | SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE;
  if (sqlite3_initialize() != SQLITE_OK) fail(NULL);
  if (sqlite3_open_v2(String_val(path), &db, flags, NULL) != SQLITE_OK) fail_with(db, 1);
  return HANDLE(db);
}

value souls_db_close(value db) {
  sqlite3_close_v2(DB(db));
  return Val_unit;
}

/* Blocking sections start without handling signals: a handler that raises an exception would skip the
   rest of the function. They are handled after it. */

value souls_db_exec(value db, value sql) {
  /* This may wait for a lock that another domain can only release while the runtime is free. */
  char *text = caml_stat_strdup(String_val(sql));
  int rc;
  caml_enter_blocking_section_no_pending();
  rc = sqlite3_exec(DB(db), text, NULL, NULL, NULL);
  caml_leave_blocking_section();
  caml_stat_free(text);
  if (rc != SQLITE_OK) fail(DB(db));
  return Val_unit;
}

value souls_db_prepare(value db, value sql) {
  /* The first statement reads the schema, for which it may have to wait like a first step. */
  sqlite3_stmt *stmt = NULL;
  char *text = caml_stat_strdup(String_val(sql));
  int rc;
  caml_enter_blocking_section_no_pending();
  rc = sqlite3_prepare_v3(DB(db), text, -1, SQLITE_PREPARE_PERSISTENT, &stmt, NULL);
  caml_leave_blocking_section();
  caml_stat_free(text);
  if (rc != SQLITE_OK) fail(DB(db));
  return HANDLE(stmt);
}

value souls_db_finalize(value stmt) {
  sqlite3_finalize(STMT(stmt));
  return Val_unit;
}

value souls_db_rowid(value db) { return Val_long(sqlite3_last_insert_rowid(DB(db))); }
/* Whether no transaction is open. */
value souls_db_idle(value db) { return Val_bool(sqlite3_get_autocommit(DB(db))); }
value souls_db_changes(value db) { return Val_long(sqlite3_changes(DB(db))); }

/* Statements */

/* Lone surrogates can only come from JSON escapes; they are stored as U+FFFD. */
static int bind_text(sqlite3_stmt *stmt, int index, value text) {
  const char *start = String_val(text), *scan = start;
  mlsize_t size = caml_string_length(text);
  while ((scan = memchr(scan, 0xed, size - (scan - start))) != NULL) {
    if (scan + 2 < start + size && (unsigned char)scan[1] >= 0xa0) {
      char *copy = sqlite3_malloc64(size + 1);
      if (copy == NULL) return SQLITE_NOMEM;
      memcpy(copy, start, size);
      for (mlsize_t i = 0; i + 2 < size; i++)
        if ((unsigned char)copy[i] == 0xed && (unsigned char)copy[i + 1] >= 0xa0)
          memcpy(copy + i, "\xef\xbf\xbd", 3);
      return sqlite3_bind_text64(stmt, index, copy, size, sqlite3_free, SQLITE_UTF8);
    }
    scan++;
  }
  return sqlite3_bind_text64(stmt, index, start, size, SQLITE_TRANSIENT, SQLITE_UTF8);
}

value souls_db_bind(value stmt, value params) {
  sqlite3_stmt *s = STMT(stmt);
  for (int index = 1; params != Val_emptylist; params = Field(params, 1), index++) {
    value param = Field(params, 0);
    int rc;
    if (Is_long(param))
      rc = sqlite3_bind_null(s, index);
    else {
      value content = Field(param, 0);
      switch (Tag_val(param)) {
      case 0: rc = sqlite3_bind_int64(s, index, Long_val(content)); break;
      case 1: rc = sqlite3_bind_double(s, index, Double_val(content)); break;
      case 2: rc = bind_text(s, index, content); break;
      default:
        rc = sqlite3_bind_blob64(s, index, String_val(content), caml_string_length(content),
                                 SQLITE_TRANSIENT);
      }
    }
    if (rc != SQLITE_OK) fail(sqlite3_db_handle(s));
  }
  return Val_unit;
}

/* The first step may wait for a lock that another domain or thread can only release while the
   runtime is free. */
static int step(sqlite3_stmt *stmt) {
  int rc;
  if (sqlite3_stmt_busy(stmt)) return sqlite3_step(stmt);
  caml_enter_blocking_section_no_pending();
  rc = sqlite3_step(stmt);
  caml_leave_blocking_section();
  return rc;
}

value souls_db_step(value stmt) {
  int rc = step(STMT(stmt));
  if (rc == SQLITE_ROW) return Val_true;
  if (rc == SQLITE_DONE) return Val_false;
  fail(sqlite3_db_handle(STMT(stmt)));
}

value souls_db_reset(value stmt) {
  sqlite3_reset(STMT(stmt));
  return Val_unit;
}

/* Columns */

value souls_col_int(value stmt, value col) {
  sqlite3_int64 number = sqlite3_column_int64(STMT(stmt), Int_val(col));
  return Val_long(number > Max_long ? Max_long : number < Min_long ? Min_long : number);
}

double souls_col_real(value stmt, intnat col) { return sqlite3_column_double(STMT(stmt), (int)col); }

value souls_col_null(value stmt, value col) {
  return Val_bool(sqlite3_column_type(STMT(stmt), Int_val(col)) == SQLITE_NULL);
}

value souls_col_text(value stmt, value col) {
  const char *text = (const char *)sqlite3_column_text(STMT(stmt), Int_val(col));
  /* Like node:sqlite, text ends at its first NUL. */
  return caml_copy_string(text ? text : "");
}

value souls_col_count(value stmt) { return Val_int(sqlite3_column_count(STMT(stmt))); }

value souls_col_name(value stmt, value col) {
  return caml_copy_string(sqlite3_column_name(STMT(stmt), Int_val(col)));
}

/* 1 integer, 2 real, 3 text, 4 blob, 5 null */
value souls_col_type(value stmt, value col) {
  return Val_int(sqlite3_column_type(STMT(stmt), Int_val(col)));
}
