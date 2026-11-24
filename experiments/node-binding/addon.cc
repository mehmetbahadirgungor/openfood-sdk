#include <node_api.h>

#include <cstdint>
#include <dlfcn.h>
#include <string>
#include <vector>

using AbiVersion = std::uint32_t (*)();
using NativeSearch = std::intptr_t (*)(
    const std::uint8_t*, std::size_t, std::uint8_t*, std::size_t);

static napi_value fail(napi_env env, const char* message) {
  napi_throw_error(env, "ERR_OPENFOOD_PROVIDER", message);
  return nullptr;
}

static bool read_utf8(napi_env env, napi_value value, std::string* output) {
  std::size_t length = 0;
  if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) return false;
  output->resize(length + 1);
  if (napi_get_value_string_utf8(env, value, output->data(), output->size(), &length) != napi_ok) return false;
  output->resize(length);
  return true;
}

static napi_value search(napi_env env, napi_callback_info info) {
  std::size_t argc = 2;
  napi_value args[2];
  if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 2) {
    return fail(env, "search expects libraryPath and query");
  }

  std::string library_path;
  std::string query;
  if (!read_utf8(env, args[0], &library_path) || !read_utf8(env, args[1], &query)) {
    return fail(env, "libraryPath and query must be strings");
  }

  void* handle = dlopen(library_path.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (handle == nullptr) {
    const char* detail = dlerror();
    return fail(env, detail == nullptr ? "could not load provider library" : detail);
  }
  auto abi_version = reinterpret_cast<AbiVersion>(dlsym(handle, "poc_abi_version"));
  auto native_search = reinterpret_cast<NativeSearch>(dlsym(handle, "poc_search"));
  if (abi_version == nullptr || native_search == nullptr || abi_version() != 1) {
    dlclose(handle);
    return fail(env, "missing or incompatible provider ABI");
  }

  const auto input = reinterpret_cast<const std::uint8_t*>(query.data());
  std::vector<std::uint8_t> output(query.size() + 32, 0);
  const auto count = native_search(input, query.size(), output.data(), output.size());
  dlclose(handle);
  if (count < 0 || static_cast<std::size_t>(count) >= output.size()) {
    return fail(env, "native provider rejected query");
  }

  napi_value result;
  if (napi_create_string_utf8(env, reinterpret_cast<const char*>(output.data()),
                              static_cast<std::size_t>(count), &result) != napi_ok) {
    return fail(env, "could not encode provider result");
  }
  return result;
}

static napi_value call_provider(napi_env env, napi_callback_info info) {
  std::size_t argc = 2;
  napi_value args[2];
  if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 2) {
    return fail(env, "callProvider expects callback and query");
  }
  napi_valuetype callback_type;
  if (napi_typeof(env, args[0], &callback_type) != napi_ok || callback_type != napi_function) {
    return fail(env, "callback must be a function");
  }
  napi_value global;
  napi_value result;
  if (napi_get_global(env, &global) != napi_ok ||
      napi_call_function(env, global, args[0], 1, &args[1], &result) != napi_ok) {
    return nullptr;  // Keep any JavaScript exception pending for the caller.
  }
  return result;  // Promise values are returned without blocking the event loop.
}

NAPI_MODULE_INIT() {
  napi_value search_function;
  napi_value callback_function;
  if (napi_create_function(env, "search", NAPI_AUTO_LENGTH, search, nullptr,
                           &search_function) != napi_ok ||
      napi_create_function(env, "callProvider", NAPI_AUTO_LENGTH, call_provider,
                           nullptr, &callback_function) != napi_ok) {
    return nullptr;
  }
  napi_set_named_property(env, exports, "search", search_function);
  napi_set_named_property(env, exports, "callProvider", callback_function);
  return exports;
}
