#include <jni.h>

#include <cstdint>
#include <dlfcn.h>
#include <string>
#include <vector>

using AbiVersion = std::uint32_t (*)();
using NativeSearch = std::intptr_t (*)(
    const std::uint8_t*, std::size_t, std::uint8_t*, std::size_t);

static void throw_java(JNIEnv* env, const char* class_name, const std::string& message) {
  jclass error_class = env->FindClass(class_name);
  if (error_class != nullptr) env->ThrowNew(error_class, message.c_str());
}

static bool to_utf8(JNIEnv* env, jstring value, std::string* output) {
  const jsize length = env->GetStringLength(value);
  const jchar* chars = env->GetStringChars(value, nullptr);
  if (chars == nullptr) return false;

  output->clear();
  output->reserve(static_cast<std::size_t>(length) * 3);
  bool valid = true;
  for (jsize index = 0; index < length; ++index) {
    std::uint32_t code_point = chars[index];
    if (code_point >= 0xd800 && code_point <= 0xdbff) {
      if (index + 1 >= length || chars[index + 1] < 0xdc00 || chars[index + 1] > 0xdfff) {
        valid = false;
        break;
      }
      code_point = 0x10000 + ((code_point - 0xd800) << 10) + (chars[++index] - 0xdc00);
    } else if (code_point >= 0xdc00 && code_point <= 0xdfff) {
      valid = false;
      break;
    }

    if (code_point <= 0x7f) {
      output->push_back(static_cast<char>(code_point));
    } else if (code_point <= 0x7ff) {
      output->push_back(static_cast<char>(0xc0 | (code_point >> 6)));
      output->push_back(static_cast<char>(0x80 | (code_point & 0x3f)));
    } else if (code_point <= 0xffff) {
      output->push_back(static_cast<char>(0xe0 | (code_point >> 12)));
      output->push_back(static_cast<char>(0x80 | ((code_point >> 6) & 0x3f)));
      output->push_back(static_cast<char>(0x80 | (code_point & 0x3f)));
    } else {
      output->push_back(static_cast<char>(0xf0 | (code_point >> 18)));
      output->push_back(static_cast<char>(0x80 | ((code_point >> 12) & 0x3f)));
      output->push_back(static_cast<char>(0x80 | ((code_point >> 6) & 0x3f)));
      output->push_back(static_cast<char>(0x80 | (code_point & 0x3f)));
    }
  }
  env->ReleaseStringChars(value, chars);
  if (!valid) output->clear();
  return valid;
}

static jstring from_utf8(JNIEnv* env, const std::string& value) {
  std::u16string utf16;
  utf16.reserve(value.size());
  for (std::size_t index = 0; index < value.size();) {
    const auto first = static_cast<std::uint8_t>(value[index]);
    std::uint32_t code_point;
    std::size_t width;
    if (first <= 0x7f) {
      code_point = first;
      width = 1;
    } else if ((first & 0xe0) == 0xc0) {
      code_point = first & 0x1f;
      width = 2;
    } else if ((first & 0xf0) == 0xe0) {
      code_point = first & 0x0f;
      width = 3;
    } else if ((first & 0xf8) == 0xf0) {
      code_point = first & 0x07;
      width = 4;
    } else {
      return nullptr;
    }
    if (index + width > value.size()) return nullptr;
    for (std::size_t offset = 1; offset < width; ++offset) {
      const auto continuation = static_cast<std::uint8_t>(value[index + offset]);
      if ((continuation & 0xc0) != 0x80) return nullptr;
      code_point = (code_point << 6) | (continuation & 0x3f);
    }
    if ((width == 2 && code_point < 0x80) ||
        (width == 3 && code_point < 0x800) ||
        (width == 4 && code_point < 0x10000) ||
        (code_point >= 0xd800 && code_point <= 0xdfff) || code_point > 0x10ffff) {
      return nullptr;
    }
    if (code_point <= 0xffff) {
      utf16.push_back(static_cast<char16_t>(code_point));
    } else {
      code_point -= 0x10000;
      utf16.push_back(static_cast<char16_t>(0xd800 + (code_point >> 10)));
      utf16.push_back(static_cast<char16_t>(0xdc00 + (code_point & 0x3ff)));
    }
    index += width;
  }
  return env->NewString(reinterpret_cast<const jchar*>(utf16.data()),
                        static_cast<jsize>(utf16.size()));
}

extern "C" JNIEXPORT jstring JNICALL
Java_poc_NativeProvider_search(JNIEnv* env, jclass, jstring library_path, jstring query) {
  if (library_path == nullptr || query == nullptr) {
    throw_java(env, "java/lang/IllegalArgumentException", "path and query are required");
    return nullptr;
  }

  const char* path_chars = env->GetStringUTFChars(library_path, nullptr);
  if (path_chars == nullptr) return nullptr;
  const std::string path(path_chars);
  env->ReleaseStringUTFChars(library_path, path_chars);

  std::string query_utf8;
  if (!to_utf8(env, query, &query_utf8)) {
    throw_java(env, "java/lang/IllegalArgumentException", "query is not valid Unicode");
    return nullptr;
  }

  void* handle = dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (handle == nullptr) {
    const char* detail = dlerror();
    const std::string message = detail == nullptr ? "dlopen failed" : detail;
    throw_java(env, "java/lang/UnsatisfiedLinkError", message);
    return nullptr;
  }

  auto abi_version = reinterpret_cast<AbiVersion>(dlsym(handle, "poc_abi_version"));
  auto native_search = reinterpret_cast<NativeSearch>(dlsym(handle, "poc_search"));
  if (abi_version == nullptr || native_search == nullptr || abi_version() != 1) {
    dlclose(handle);
    throw_java(env, "java/lang/LinkageError", "missing or incompatible provider ABI");
    return nullptr;
  }

  std::vector<std::uint8_t> output(query_utf8.size() + 32, 0);
  const auto count = native_search(
      reinterpret_cast<const std::uint8_t*>(query_utf8.data()), query_utf8.size(),
      output.data(), output.size());
  dlclose(handle);

  if (count < 0 || static_cast<std::size_t>(count) >= output.size()) {
    throw_java(env, "java/lang/IllegalArgumentException", "native provider rejected query");
    return nullptr;
  }

  output[static_cast<std::size_t>(count)] = 0;
  const std::string result(reinterpret_cast<const char*>(output.data()),
                           static_cast<std::size_t>(count));
  jstring converted = from_utf8(env, result);
  if (converted == nullptr) {
    throw_java(env, "java/lang/IllegalArgumentException", "provider returned invalid UTF-8");
  }
  return converted;
}
