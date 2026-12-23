#include <jni.h>
#include <android/log.h>
#include <fcntl.h>
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace node {
// nodejs-mobile exposes the normal Node entry point from libnode.so.
extern int Start(int argc, char* argv[]);
}

namespace {

constexpr const char* kTag = "AnivexaNode";

std::string ToString(JNIEnv* env, jstring value) {
  if (value == nullptr) return {};
  const char* chars = env->GetStringUTFChars(value, nullptr);
  if (chars == nullptr) return {};
  std::string result(chars);
  env->ReleaseStringUTFChars(value, chars);
  return result;
}

void SetEnv(const char* name, const std::string& value) {
  setenv(name, value.c_str(), 1);
}

void WriteAll(int fd, const std::string& text) {
  size_t written = 0;
  while (written < text.size()) {
    const ssize_t count = write(fd, text.data() + written, text.size() - written);
    if (count <= 0) break;
    written += static_cast<size_t>(count);
  }
}

}  // namespace

extern "C" JNIEXPORT jint JNICALL
Java_com_animewatcher_app_NodeRuntime_nativeStart(
    JNIEnv* env,
    jobject /* this */,
    jobjectArray arguments,
    jstring working_dir,
    jstring native_lib_dir,
    jstring home_dir,
    jstring tmp_dir,
    jint port,
    jstring base_path,
    jint parent_pid,
    jstring log_path) {
  const std::string server_dir = ToString(env, working_dir);
  const std::string native_dir = ToString(env, native_lib_dir);
  const std::string home = ToString(env, home_dir);
  const std::string tmp = ToString(env, tmp_dir);
  const std::string base = ToString(env, base_path);
  const std::string log_file = ToString(env, log_path);

  const jsize argc = env->GetArrayLength(arguments);
  std::vector<std::string> arg_strings;
  arg_strings.reserve(static_cast<size_t>(argc));
  size_t buffer_size = 0;
  for (jsize i = 0; i < argc; ++i) {
    auto element = static_cast<jstring>(env->GetObjectArrayElement(arguments, i));
    std::string value = ToString(env, element);
    if (element != nullptr) env->DeleteLocalRef(element);
    buffer_size += value.size() + 1;
    arg_strings.push_back(std::move(value));
  }

  // libuv requires argv strings in one contiguous allocation.
  std::vector<char> arg_buffer(buffer_size);
  std::vector<char*> argv;
  argv.reserve(arg_strings.size());
  size_t offset = 0;
  for (const auto& value : arg_strings) {
    std::memcpy(arg_buffer.data() + offset, value.data(), value.size());
    arg_buffer[offset + value.size()] = '\0';
    argv.push_back(arg_buffer.data() + offset);
    offset += value.size() + 1;
  }

  SetEnv("NODE_PATH", server_dir + "/node_modules");
  SetEnv("HOME", home);
  SetEnv("TMPDIR", tmp);
  SetEnv("TMP", tmp);
  SetEnv("TEMP", tmp);
  SetEnv("ANIVEXA_NATIVE_LIB_DIR", native_dir);
  SetEnv("PORT", std::to_string(port));
  SetEnv("ANIVEXA_PARENT_PID", std::to_string(parent_pid));
  if (base.empty()) {
    unsetenv("BASE_PATH");
  } else {
    SetEnv("BASE_PATH", base);
  }

  const int log_fd = open(log_file.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (log_fd >= 0) {
    dup2(log_fd, STDOUT_FILENO);
    dup2(log_fd, STDERR_FILENO);
    if (log_fd > STDERR_FILENO) close(log_fd);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    setvbuf(stderr, nullptr, _IONBF, 0);
  } else {
    __android_log_print(ANDROID_LOG_ERROR, kTag,
                        "Could not open Node log %s: %s", log_file.c_str(),
                        std::strerror(errno));
  }

  if (chdir(server_dir.c_str()) != 0) {
    const std::string error =
        "Could not enter server directory " + server_dir + ": " + std::strerror(errno);
    __android_log_print(ANDROID_LOG_ERROR, kTag, "%s", error.c_str());
    WriteAll(STDERR_FILENO, error + "\n");
  }

  __android_log_print(ANDROID_LOG_INFO, kTag,
                      "Starting bundled Node runtime on port %d from %s",
                      static_cast<int>(port), server_dir.c_str());
  WriteAll(STDOUT_FILENO, "[AnimeWatcher] Starting bundled Node runtime on port " +
                              std::to_string(port) + "\n");

  const int exit_code = node::Start(static_cast<int>(argv.size()), argv.data());

  __android_log_print(ANDROID_LOG_INFO, kTag, "Node runtime exited with code %d",
                      exit_code);
  WriteAll(STDERR_FILENO,
           "[AnimeWatcher] Node runtime exited with code " +
               std::to_string(exit_code) + "\n");
  return static_cast<jint>(exit_code);
}
