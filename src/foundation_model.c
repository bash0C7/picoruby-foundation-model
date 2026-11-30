/* picoruby-foundation-model: mruby C glue for Apple Intelligence (Foundation Models).
 *
 * Thin marshalling only. The session lifecycle and the framework call live in
 * Swift (ext/FoundationModelMac/Sources/FoundationModelMac/FoundationModelMac.swift), exposed as a
 * plain C ABI; each method here is a 1:1 marshal of one @c Swift function.
 *
 * picoruby's gem build compiles only top-level src/*.c, so the binding lives
 * directly here (no src/mruby/ split — this gem targets one VM). macOS host /
 * full mruby VM only; mruby/c (femtoruby) is unsupported. */
#if defined(PICORB_VM_MRUBY)

#include "mruby.h"
#include "mruby/presym.h"
#include "mruby/string.h"
#include "mruby/error.h"
#include "mruby/data.h"
#include "mruby/class.h"
#include <stdint.h>
#include <stdlib.h>

char *fmm_availability_check(void);
void *fmm_session_new(const char *instructions);
void fmm_session_free(void *handle);
int32_t fmm_session_start(void *handle, const char *prompt, const char *spec, int64_t timeout_ms, char **error_out);
int32_t fmm_session_poll(void *handle, char **text_out);

/* Unavailability reason as a String, or nil when Apple Intelligence is ready. */
static mrb_value
mrb_fm_s_availability_reason(mrb_state *mrb, mrb_value klass)
{
  char *r = fmm_availability_check();
  if (!r) return mrb_nil_value();
  mrb_value s = mrb_str_new_cstr(mrb, r);
  free(r);
  return s;
}

static struct RClass *
fm_error_class(mrb_state *mrb, mrb_sym name)
{
  return mrb_class_get_under_id(mrb, mrb_module_get_id(mrb, MRB_SYM(FoundationModel)), name);
}

static void
fm_raise_with(mrb_state *mrb, struct RClass *klass, char *msg)
{
  mrb_value m = mrb_str_new_cstr(mrb, msg);
  free(msg);
  mrb_exc_raise(mrb, mrb_exc_new_str(mrb, klass, m));
}

static void
fm_session_free(mrb_state *mrb, void *handle)
{
  if (handle) fmm_session_free(handle);
}

static const struct mrb_data_type fm_session_type = { "FoundationModel::Session", fm_session_free };

static mrb_value
mrb_fm_session_open(mrb_state *mrb, mrb_value self)
{
  const char *instructions;
  mrb_get_args(mrb, "z!", &instructions);
  void *old = DATA_PTR(self);
  if (old) fmm_session_free(old);
  mrb_data_init(self, fmm_session_new(instructions), &fm_session_type);
  return self;
}

static void *
fm_session_handle(mrb_state *mrb, mrb_value self)
{
  void *handle = mrb_data_get_ptr(mrb, self, &fm_session_type);
  if (!handle) mrb_raise(mrb, E_RUNTIME_ERROR, "session is not open");
  return handle;
}

static mrb_value
mrb_fm_session_start(mrb_state *mrb, mrb_value self)
{
  const char *prompt;
  const char *spec;
  mrb_int timeout_ms;
  mrb_get_args(mrb, "zz!i", &prompt, &spec, &timeout_ms);
  void *handle = fm_session_handle(mrb, self);

  char *err = NULL;
  if (fmm_session_start(handle, prompt, spec, (int64_t)timeout_ms, &err) != 0) {
    fm_raise_with(mrb, fm_error_class(mrb, MRB_SYM(GenerationError)), err);
  }
  return mrb_nil_value();
}

static mrb_value
mrb_fm_session_poll(mrb_state *mrb, mrb_value self)
{
  void *handle = fm_session_handle(mrb, self);

  char *text = NULL;
  int32_t status = fmm_session_poll(handle, &text);
  if (status == 3) return mrb_nil_value();
  if (status == 2) fm_raise_with(mrb, fm_error_class(mrb, MRB_SYM(TimeoutError)), text);
  if (status != 0) fm_raise_with(mrb, fm_error_class(mrb, MRB_SYM(GenerationError)), text);
  mrb_value result = mrb_str_new_cstr(mrb, text);
  free(text);
  return result;
}

void
mrb_picoruby_foundation_model_gem_init(mrb_state *mrb)
{
  struct RClass *module_FM = mrb_define_module_id(mrb, MRB_SYM(FoundationModel));
  mrb_define_class_method_id(mrb, module_FM, MRB_SYM(_availability_reason),
                             mrb_fm_s_availability_reason, MRB_ARGS_NONE());

  struct RClass *class_Session = mrb_define_class_under_id(mrb, module_FM, MRB_SYM(Session), mrb->object_class);
  MRB_SET_INSTANCE_TT(class_Session, MRB_TT_CDATA);
  mrb_define_method_id(mrb, class_Session, MRB_SYM(_open), mrb_fm_session_open, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Session, MRB_SYM(_start), mrb_fm_session_start, MRB_ARGS_REQ(3));
  mrb_define_method_id(mrb, class_Session, MRB_SYM(_poll), mrb_fm_session_poll, MRB_ARGS_NONE());
}

void
mrb_picoruby_foundation_model_gem_final(mrb_state *mrb)
{
}

#else
#error "picoruby-foundation-model targets the full mruby VM (MicroRuby) only; mruby/c (femtoruby) is not supported."
#endif
